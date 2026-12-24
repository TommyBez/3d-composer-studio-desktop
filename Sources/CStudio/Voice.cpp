#include "Studio.h"
#include "world/dio.h"
#include "world/stonemask.h"
#include "world/cheaptrick.h"
#include "world/d4c.h"
#include "world/synthesis.h"

#include <algorithm>
#include <atomic>
#include <dispatch/dispatch.h>
#include <cmath>
#include <memory>
#include <vector>

namespace {
constexpr double period = 5.0;
using Vec = std::vector<double>;
struct Frames {
    Vec audio, times, f0;
    Frames(const float* pcm, int count, int rate) : audio(pcm, pcm + count) {
        DioOption opts;
        InitializeDioOption(&opts);
        opts.frame_period = period;
        opts.f0_floor = 62;
        opts.f0_ceil = 1200;
        opts.speed = (rate == 48000 ? 4 : 2);
        opts.allowed_range = 0.16;
        int n = GetSamplesForDIO(rate, count, period);
        times.resize(n);
        f0.resize(n);
        Vec raw(n);
        Dio(audio.data(), count, rate, &opts, times.data(), raw.data());
        StoneMask(audio.data(), count, rate, times.data(), raw.data(), n, f0.data());
        for (auto& hz : f0)
            if (!std::isfinite(hz) || hz < 55.0 || hz > 1300.0)
                hz = 0;
    }
};
struct Grid {
    Vec data;
    std::vector<double*> rows;
    Grid(int n, int width) : data(size_t(n) * width), rows(n) {
        for (int i = 0; i < n; ++i)
            rows[i] = data.data() + size_t(i) * width;
    }
};
} // namespace

int orb_pitch(const float* input, int count, int rate, double* f0, int capacity) {
    if (!input || !f0 || count < 2048 || count > 28800000 || (rate != 24000 && rate != 48000))
        return 0;
    const int n = GetSamplesForDIO(rate, count, period);
    if (n > capacity)
        return 0;
    try {
        Frames analysis(input, count, rate);
        std::copy(analysis.f0.begin(), analysis.f0.end(), f0);
        return n;
    } catch (...) {
        return 0;
    }
}

namespace {
// These parallel passes run in the background clip preparer, never in the
// live render callback. Each WORLD worker owns its FFTs and RNG state.
template <class Function> bool parallel(size_t jobs, const Function& job) {
    if (jobs == 1) {
        job(0);
        return true;
    }
    struct Batch {
        const Function& run;
        std::atomic<bool> failed{false};
    } batch{job};
    dispatch_apply_f(jobs, DISPATCH_APPLY_AUTO, &batch, [](void* p, size_t i) noexcept {
        auto& work = *static_cast<Batch*>(p);
        try {
            work.run(i);
        } catch (...) {
            work.failed.store(true, std::memory_order_relaxed);
        }
    });
    return !batch.failed.load(std::memory_order_relaxed);
}

constexpr int rate = 48000;
struct Line {
    const double* target;
    float formant;
    float* destination;
};
} // namespace

bool orb_voice(const float* input, int count, const double* source, int frames, const double* target,
               float formant, float* out, const double* other, float shift, float* companion) {
    if (!input || !source || !out || !target || count < 2048 || count > rate * 12 ||
        frames != GetSamplesForDIO(rate, count, period) || !(formant > 0.5f && formant < 2.f) ||
        (other && (!companion || !(shift > 0.5f && shift < 2.f))))
        return false;
    try {
        Vec audio(input, input + count), times(frames);
        for (int i = 0; i < frames; ++i)
            times[i] = i * period / 1000.;
        CheapTrickOption spectral;
        InitializeCheapTrickOption(rate, &spectral);
        spectral.f0_floor = 62;
        spectral.fft_size = GetFFTSizeForCheapTrick(rate, &spectral);
        D4COption d4;
        InitializeD4COption(&d4);
        const int size = spectral.fft_size, bins = size / 2 + 1;
        Grid spec(frames, bins), noise(frames, bins);
        // Keep all waveform context across tile boundaries. Partition only
        // the requested output frames. Aperiodicity is the costlier stage.
        const int slices = std::min(4, (frames + 95) / 96);
        const int envelopes = (slices + 1) / 2;
        if (!parallel(envelopes + slices, [&](int job) {
                const bool envelope = job < envelopes;
                const int index = envelope ? job : job - envelopes;
                const int tiles = envelope ? envelopes : slices;
                const int begin = frames * index / tiles;
                const int n = frames * (index + 1) / tiles - begin;
                if (envelope) {
                    CheapTrick(audio.data(), count, rate, times.data() + begin, source + begin, n, &spectral,
                               spec.rows.data() + begin);
                } else {
                    D4C(audio.data(), count, rate, times.data() + begin, source + begin, n, size, &d4,
                        noise.rows.data() + begin);
                }
            }))
            return false;

        // Both harmonies share the source pitch, spectral envelope and
        // aperiodicity. Only the formant transform and synthesis differ.
        Line lines[2] = {{target, formant, out}, {other, shift, companion}};
        return parallel(other ? 2 : 1, [&](size_t index) {
            const auto& line = lines[index];
            Grid shifted(frames, bins);
            Vec pitch(frames), y(count);
            for (int i = 0; i < frames; ++i) {
                double f = source[i];
                if (f > 0 && line.target[i] > 0 && std::isfinite(line.target[i]))
                    // Retain the lower octave of a baritone below G2.
                    f = std::clamp(line.target[i], 30., 1920.);
                pitch[i] = f;
                if (f <= 0 || std::abs(line.formant - 1.f) < 0.001f) {
                    std::copy_n(spec.rows[i], bins, shifted.rows[i]);
                    continue;
                }
                for (int j = 0; j < bins; ++j) {
                    const double position = j / double(line.formant);
                    const int a = std::min(bins - 2, int(position));
                    const double blend = std::clamp(position - a, 0., 1.);
                    shifted.rows[i][j] =
                        std::max(1e-16, (1 - blend) * spec.rows[i][a] + blend * spec.rows[i][a + 1]);
                }
            }
            Synthesis(pitch.data(), frames, shifted.rows.data(), noise.rows.data(), size, period, rate, count,
                      y.data());
            for (int i = 0; i < count; ++i) {
                const double p = i * (1000. / (rate * period));
                const int a = std::min(frames - 2, int(p));
                const double blend = (pitch[a] > 0 ? 1. - (p - a) : 0.) + (pitch[a + 1] > 0 ? p - a : 0.);
                const double v = std::isfinite(y[i]) ? std::clamp(y[i], -4., 4.) : 0.;
                line.destination[i] =
                    static_cast<float>(std::clamp(blend, 0., 1.) * (v - input[i]) + input[i]);
            }
        });
    } catch (...) {
        return false;
    }
}
