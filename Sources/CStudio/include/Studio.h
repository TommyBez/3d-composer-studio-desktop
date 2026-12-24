#pragma once
#include <stdint.h>
#include <stdbool.h>
#ifdef __cplusplus
extern "C" {
#endif

const char* orb_engine_digest(void);

// Rust and Swift use these values. Engine/src/abi.rs is tested against them.
#define ORB_RATE 48000
#define ORB_BANK_RATE 44100
#define ORB_TRACKS 64
// The tracks come first, then the left and the right side of the master.
#define ORB_MASTER_METER 64
#define ORB_METERS 66
#define ORB_STEM_FRAMES 4096
#define ORB_TRACK_NOTES 32768
#define ORB_POINTS 64
#define ORB_BEND_CENTS 200
#define ORB_PRESSURE_PERCENT 140
#define ORB_CLIP_FRAMES 115200000
// How long the effects ring after a song that does not loop.
#define ORB_TAIL_FRAMES 144000
#define ORB_TEMPO_MIN 30
#define ORB_TEMPO_MAX 260

// The controller publishes immutable snapshots. Only the audio thread renders.
// Objects are prepared and destroyed by the host, never by the render callback.
typedef struct MusicBank MusicBank;
typedef struct MusicDevice MusicDevice;
typedef struct MusicScore MusicScore;
typedef struct MusicClip MusicClip;

typedef struct {
    uint32_t key, velocity, offset, length, loop_at;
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
    uint32_t identity, sound, samples;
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
// The host time of the first frame, or 0 when it is unknown.
void orb_render(MusicDevice*, float* left, float* right, uint32_t frames, uint64_t host);
uint64_t orb_transport_host(const MusicDevice*);
uint32_t orb_latency(void);

// Exclusive offline device only. A block holds up to ORB_STEM_FRAMES. The last
// stereo pair is the common effects return. Pointers expire on render/free.
typedef struct MusicStems MusicStems;
MusicStems* orb_stems_create(uint32_t tracks);
void orb_stems_free(MusicStems*);
bool orb_stems_render(MusicDevice*, MusicStems*, uint32_t frames);
const float* orb_stems_channel(const MusicStems*, uint32_t index, bool right);

#ifdef __cplusplus
}
#endif
