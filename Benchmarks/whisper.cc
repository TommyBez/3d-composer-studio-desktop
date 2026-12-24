#include <whisper.h>
#include <chrono>
#include <fstream>
#include <iostream>
#include <vector>

// The same 16 kHz utterances and decoding defaults as the CLI trial, with a persistent context.
int main(int argc, char** argv) {
    if (argc < 2) return 1;
    auto options = whisper_context_default_params();
    auto tic = std::chrono::steady_clock::now();
    auto elapsed = [&] {return std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now()-tic).count();};
    auto* ctx = whisper_init_from_file_with_params(argv[1], options);
    if (!ctx) return 2;
    std::cerr << "Load model ms " << elapsed() << "\n";
    auto p = whisper_full_default_params(WHISPER_SAMPLING_BEAM_SEARCH);
    p.n_threads = 4;
    p.language = "auto";
    p.no_context = true;
    p.no_timestamps = true;
    p.print_progress = p.print_timestamps = p.print_realtime = false;
    if (argc > 2) p.audio_ctx = atoi(argv[2]);
    if (argc > 3) p.single_segment = true;
    // Take the phrases of speech.mjs in order. The first one runs twice, to separate the warmup.
    for (int i = -1;; ++i) {
        std::ifstream src(".build/speech/"+std::to_string(std::max(i,0))+".16000", std::ios::binary);
        if (i > 0 && !src) break;
        int16_t s;
        std::vector<float> audio;
        while (src.read((char*)&s, 2)) audio.push_back(s/32768.f);
        if (!audio.size()) return 3;
        tic = std::chrono::steady_clock::now();
        if (whisper_full(ctx,p,audio.data(),(int)audio.size())) return 4;
        std::cout << i << '\t' << (int)elapsed() << '\t';
        for(int j=0;j<whisper_full_n_segments(ctx); j++) std::cout << whisper_full_get_segment_text(ctx,j);
        std::cout << std::endl;
    }
    whisper_free(ctx);
}
