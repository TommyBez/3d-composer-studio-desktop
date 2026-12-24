// Small pitch corrections using pitch-synchronous overlap-add. The singer's
// original signal remains untouched in unvoiced regions, including consonants.
// Algorithm references in docs/strumenti.md.
#include "Studio.h"
#include <algorithm>
#include <cmath>
#include <vector>

namespace {
constexpr double pi = 3.14159265358979323846;
constexpr int hop = 240; // one 5 ms frame at 48 kHz

struct Island {
    const float* input;
    const double* f0;
    const double* target;
    int first, end, samples;

    double length(double x, const double* hz) const {
        const double t = std::clamp(x / hop, double(first), double(end - 1));
        const int a = int(t), b = std::min(a + 1, end - 1);
        return 48000. / (hz[a] + (t - a) * (hz[b] - hz[a]));
    }

    // Follow the estimated fundamental, using waveform correlation to keep
    // adjacent periods coherent when the singer scoops into a note.
    int next(int current, int direction) const {
        double period = length(current, f0);
        period = length(current + direction * period * 0.5, f0);
        const int center = int(std::round(current + direction * period));
        const int half = int(period * 0.48);
        const int radius = std::max(2, int(period * 0.09));
        if (std::min(current, center) - half - radius < 0 ||
            std::max(current, center) + half + radius >= samples)
            return center;
        double best = -2.;
        int mark = center;
        for (int delta = -radius; delta <= radius; ++delta) {
            double dot = 0, energy = 1e-14;
            for (int i = -half; i <= half; i += 3) {
                const double a = input[current + i], b = input[center + delta + i];
                dot += a * b;
                energy += a * a + b * b;
            }
            const double quality = 2 * dot / energy - 0.02 * delta * delta / (radius * radius);
            if (quality > best) {
                best = quality;
                mark = center + delta;
            }
        }
        return mark;
    }

    void synthesize(float* out) const {
        const int lo = first * hop, hi = std::min(samples, end * hop);
        if (hi - lo < 6 * hop)
            return;
        const int middle = (lo + hi) / 2, half = int(length(middle, f0) * 0.5);
        int anchor = middle;
        for (int i = middle - half; i <= middle + half; ++i) {
            if (std::abs(input[i]) > std::abs(input[anchor]))
                anchor = i;
        }
        std::vector<int> marks;
        for (int t = anchor; t >= lo; t = next(t, -1))
            marks.push_back(t);
        std::reverse(marks.begin(), marks.end());
        for (int t = next(anchor, 1); t < hi; t = next(t, 1))
            marks.push_back(t);
        if (marks.size() < 4)
            return;

        std::vector<float> sum(hi - lo), window(hi - lo);
        std::size_t mark = 0;
        for (double t = marks.front(); t < hi;) {
            while (mark + 1 < marks.size() && marks[mark] + marks[mark + 1] < 2 * t)
                ++mark;
            const double targetPeriod = length(t + 0.5 * length(t, target), target);
            const int center = marks[mark];
            const int reach = int(std::ceil(std::max(length(center, f0), targetPeriod)));
            const int start = std::max(lo, int(t) - reach), finish = std::min(hi, int(t) + reach + 1);
            for (int j = start; j < finish; ++j) {
                const double from = center + (j - t);
                if (from < 0 || from >= samples - 1)
                    continue;
                const int a = int(from);
                const float x = input[a] + float(from - a) * (input[a + 1] - input[a]);
                const float w = float(0.5 + 0.5 * std::cos(pi * (j - t) / reach));
                sum[j - lo] += w * x;
                window[j - lo] += w;
            }
            t += targetPeriod;
        }
        for (int i = lo; i < hi; ++i) {
            const float edge = std::min({1.f, float(i - lo) / 480, float(hi - i - 1) / 480});
            const float weight = window[i - lo];
            if (weight < 0.05f)
                continue;
            const float blend = std::min(1.f, weight * 1.6f) * edge * edge * (3 - 2 * edge);
            out[i] = input[i] + blend * (sum[i - lo] / weight - input[i]);
        }
    }
};
} // namespace

bool orb_tune(const float* input, int count, const double* source, const double* target, int frames,
              float* out) {
    if (!input || !out || !source || !target || count < 2048 || count > 48000 * 24 ||
        frames != count / hop + 1)
        return false;
    const auto voiced = [&](int i) {
        return source[i] >= 55 && source[i] <= 1300 && target[i] >= 50 && target[i] <= 1500;
    };
    try {
        std::copy_n(input, count, out);
        int pos = 0;
        while (pos < frames) {
            if (!voiced(pos)) {
                ++pos;
                continue;
            }
            const int start = pos++;
            while (pos < frames && voiced(pos) && std::abs(std::log2(source[pos] / source[pos - 1])) < 0.19)
                ++pos;
            Island{input, source, target, start, pos, count}.synthesize(out);
        }
        return true;
    } catch (...) {
        return false;
    }
}
