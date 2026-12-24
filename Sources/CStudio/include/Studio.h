#pragma once
#include <stdint.h>
#include <stdbool.h>
#ifdef __cplusplus
extern "C" {
#endif

const char* orb_engine_digest(void);

// The controller publishes immutable snapshots. Only the audio thread renders.
// Objects are prepared and destroyed by the host, never by the render callback.
typedef struct MusicBank MusicBank;
typedef struct MusicDevice MusicDevice;
typedef struct MusicScore MusicScore;
typedef struct MusicClip MusicClip;

typedef struct {
    uint32_t key, velocity, rr, offset, length, loop;
    float cents;
} SampleZone;
typedef struct {
    uint32_t frame, length, pitch, seed;
    float velocity;
    uint32_t point_start, point_count;
} ScoreEvent;
typedef struct {
    int16_t cents, pressure;
} ExpressionPoint;
typedef struct {
    uint32_t identity, sound, flags;
    float level, pan, tone, reverb, delay, attack, release, touch, motion;
    float rotary, phaser, low, high, width, drive;
} StripSettings;
typedef struct {
    uint32_t length, numerator, denominator;
    float bpm, master, duck;
} ScoreSettings;
MusicBank* orb_bank_create(void);
bool orb_bank_add(MusicBank*, uint32_t sound, const float* left, const float* right, uint32_t frames,
                  const SampleZone*, uint32_t count);
void orb_bank_free(MusicBank*);
MusicClip* orb_clip_create(const float* left, const float* right, uint32_t length, uint32_t start);
void orb_clip_free(MusicClip*);
MusicScore* orb_score_create(ScoreSettings settings);
bool orb_score_append(MusicScore*, StripSettings, const ScoreEvent*, uint32_t count, const ExpressionPoint*,
                      uint32_t points, const MusicClip* clip);
MusicScore* orb_score_snapshot(const MusicScore*);
bool orb_score_reuse(MusicScore*, StripSettings, const MusicScore* previous, uint32_t index,
                     const MusicClip* clip);
void orb_score_free(MusicScore*);
MusicDevice* orb_device_create(const MusicBank*);
void orb_device_free(MusicDevice*);
void orb_publish(MusicDevice*, MusicScore*);
void orb_collect(MusicDevice*);
void orb_play(MusicDevice*, bool);
bool orb_playing(const MusicDevice*);
void orb_loop(MusicDevice*, bool);
void orb_click(MusicDevice*, bool);
void orb_seek(MusicDevice*, uint32_t);
uint32_t orb_position(const MusicDevice*);
float orb_meter(const MusicDevice*, uint32_t channel);
void orb_key(MusicDevice*, uint32_t sound, uint32_t key, uint32_t velocity, bool samples);
void orb_render(MusicDevice*, float* left, float* right, uint32_t frames);
void orb_render_at(MusicDevice*, float* left, float* right, uint32_t frames, uint64_t host);
uint64_t orb_transport_host(const MusicDevice*);
uint32_t orb_latency(void);

// Exclusive offline device only. A block holds up to 4096 frames. The last
// stereo pair is the common effects return. Pointers expire on render/free.
typedef struct MusicStems MusicStems;
MusicStems* orb_stems_create(uint32_t tracks);
void orb_stems_free(MusicStems*);
bool orb_stems_render(MusicDevice*, MusicStems*, uint32_t frames);
const float* orb_stems_channel(const MusicStems*, uint32_t index, bool right);

// Mono analysis/synthesis functions. All work happens outside Core Audio.
int orb_pitch(const float* input, int count, int rate, double* f0, int capacity);
bool orb_tune(const float* input, int count, const double* source, const double* target, int frames,
              float* out);
bool orb_voice(const float* input, int count, const double* source, int frames, const double* target,
               float formant, float* out, const double* other, float shift, float* companion);
#ifdef __cplusplus
}
#endif
