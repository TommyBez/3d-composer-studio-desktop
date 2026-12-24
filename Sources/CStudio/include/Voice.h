#pragma once
#include <stdbool.h>

// Facts of the pitch analysis that the C++ stages and their Swift callers share.
#define ORB_PITCH_HOP 240 // samples at 48 kHz, 5 ms

// Samples. Shorter sources do not give the pitch analysis enough signal.
#define ORB_ANALYSIS_MIN 2048
// Seconds: the longest take, and the longest block of one synthesis.
#define ORB_TAKE_SECONDS 600
#define ORB_VOICE_SECONDS 12

// The range a detector looks for in a sung note, in Hz.
#define ORB_SUNG_MIN 62.0
#define ORB_SUNG_MAX 1200.0

// Refinement may land slightly outside it. Anything beyond is unvoiced.
#define ORB_VOICED_MIN 55.0
#define ORB_VOICED_MAX 1300.0

#ifdef __cplusplus
extern "C" {
#endif

// Mono analysis and synthesis at 48 kHz. All work happens outside Core Audio.
int orb_pitch(const float* input, int count, double* f0, int capacity);
bool orb_tune(const float* input, int count, const double* source, const double* target, int frames,
              float* out);
bool orb_voice(const float* input, int count, const double* source, int frames, const double* target,
               float formant, float* out, const double* other, float shift, float* companion);
#ifdef __cplusplus
}
#endif
