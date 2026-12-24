//! C ABI contract in Sources/CStudio/include/Studio.h. One host writer, one
//! render thread per device. A score changes ownership exactly once at publish.
//! The callback exchanges pointers and sends the previous allocation back to
//! the host. It never waits for a new score or frees a vector or an Arc.
use crate::abi::*;
use crate::controls::{Controls, KeyEvent};
use crate::master;
use crate::mixer::{Clip, Render, Score};
use crate::sampler::Bank;
use crate::sound::Sound;
use crate::stems::Stems;
use std::cell::UnsafeCell;
use std::ptr::null_mut;
use std::sync::atomic::{
    AtomicPtr,
    Ordering::{AcqRel, Acquire, Relaxed, Release},
};
use std::sync::Arc;

pub struct Device {
    controls: Controls,
    inbox: AtomicPtr<Score>,
    retired: AtomicPtr<Score>,
    render: UnsafeCell<Render>,
}
// SAFETY: Only the render owner accesses the cell. The host must stop the source
// before destroying the device and must not run two callbacks on one device.
unsafe impl Sync for Device {}
impl Device {
    fn new(bank: Arc<Bank>) -> Self {
        Self {
            controls: Controls::default(),
            inbox: AtomicPtr::default(),
            retired: AtomicPtr::default(),
            render: UnsafeCell::new(Render::new(bank)),
        }
    }
    unsafe fn process(
        &self,
        l: &mut [f32],
        r: &mut [f32],
        host: u64,
        stems: Option<&mut Stems>,
    ) -> bool {
        let render = &mut *self.render.get();
        if self.retired.load(Acquire).is_null() {
            let p = self.inbox.swap(null_mut(), AcqRel);
            if !p.is_null() {
                let old = render.exchange(Box::from_raw(p));
                self.retired.store(Box::into_raw(old), Release);
            }
        }
        if stems
            .as_ref()
            .is_some_and(|s| s.count() != render.score.parts.len())
        {
            return false;
        }
        render.process(&self.controls, l, r, host, stems);
        true
    }
    fn collect(&self) {
        let ptr = self.retired.swap(null_mut(), AcqRel);
        if !ptr.is_null() {
            unsafe { drop(Box::from_raw(ptr)) }
        }
    }
    fn publish(&self, next: Box<Score>) {
        let previous = self.inbox.swap(Box::into_raw(next), AcqRel);
        if !previous.is_null() {
            unsafe { drop(Box::from_raw(previous)) }
        }
        self.collect();
    }
}
impl Drop for Device {
    fn drop(&mut self) {
        self.collect();
        let p = *self.inbox.get_mut();
        if !p.is_null() {
            unsafe { drop(Box::from_raw(p)) }
        }
    }
}

#[no_mangle]
pub extern "C" fn orb_bank_create() -> *mut Arc<Bank> {
    Box::into_raw(Box::new(Arc::new(Bank::default())))
}
#[no_mangle]
pub unsafe extern "C" fn orb_bank_add(
    bank: &mut Arc<Bank>,
    sound: u32,
    l: *const f32,
    r: *const f32,
    n: u32,
    zones: *const SampleZone,
    count: u32,
) -> bool {
    let Some(b) = Arc::get_mut(bank) else {
        return false;
    };
    if l.is_null() || zones.is_null() || n == 0 || count == 0 {
        return false;
    }
    b.insert(
        sound as usize,
        std::slice::from_raw_parts(l, n as usize),
        if r.is_null() {
            &[]
        } else {
            std::slice::from_raw_parts(r, n as usize)
        },
        std::slice::from_raw_parts(zones, count as usize),
    )
}
#[no_mangle]
pub unsafe extern "C" fn orb_bank_free(b: *mut Arc<Bank>) {
    drop(Box::from_raw(b));
}

#[no_mangle]
pub unsafe extern "C" fn orb_clip_create(
    left: *const f32,
    right: *const f32,
    length: u32,
    start: u32,
) -> *mut Arc<Clip> {
    if left.is_null()
        || length == 0
        || length as usize > CLIP_FRAMES
        || start.checked_add(length).is_none()
    {
        return null_mut();
    }
    let copy = |pcm| Box::from(std::slice::from_raw_parts(pcm, length as usize));
    Box::into_raw(Box::new(Arc::new(Clip {
        left: copy(left),
        right: (!right.is_null()).then(|| copy(right)),
        start,
    })))
}
#[no_mangle]
pub unsafe extern "C" fn orb_clip_free(c: *mut Arc<Clip>) {
    drop(Box::from_raw(c));
}
#[no_mangle]
pub extern "C" fn orb_score_create(info: ScoreSettings) -> *mut Score {
    if info.length < 32
        || !(TEMPO_MIN..=TEMPO_MAX).contains(&info.bpm)
        || info.numerator == 0
        || info.denominator == 0
    {
        return null_mut();
    }
    Box::into_raw(Box::new(Score {
        info,
        parts: Vec::new(),
    }))
}
unsafe fn copied<T: Clone>(ptr: *const T, count: u32) -> Vec<T> {
    if count == 0 {
        Vec::new()
    } else {
        std::slice::from_raw_parts(ptr, count as usize).to_vec()
    }
}
#[no_mangle]
pub unsafe extern "C" fn orb_score_append(
    score: &mut Score,
    strip: StripSettings,
    ptr: *const ScoreEvent,
    count: u32,
    points: *const ExpressionPoint,
    point_count: u32,
    clip: *const Arc<Clip>,
) -> bool {
    if (ptr.is_null() && count > 0)
        || (points.is_null() && point_count > 0)
        || count as usize > TRACK_NOTES
        || point_count > count * POINTS as u32
    {
        return false;
    }
    let mut events = copied(ptr, count);
    if events.iter().any(|e| {
        e.pitch > 127
            || e.frame >= score.info.length
            || e.length == 0
            || e.frame.checked_add(e.length).is_none()
            || !e.velocity.is_finite()
            || e.point_count as usize > POINTS
            || e.point_start
                .checked_add(e.point_count)
                .is_none_or(|end| end > point_count)
    }) {
        return false;
    }
    events.sort_by_key(|e| e.frame);
    let points = copied(points, point_count);
    score.push(strip, events.into(), points.into(), clip.as_ref().cloned())
}
// Writer-only snapshots own references to immutable event buffers.
// Fader/solo moves need no per-note work and never touch the render thread.
#[no_mangle]
pub extern "C" fn orb_score_snapshot(score: &Score) -> *mut Score {
    Box::into_raw(Box::new(score.clone()))
}
#[no_mangle]
pub unsafe extern "C" fn orb_score_reuse(
    score: &mut Score,
    strip: StripSettings,
    previous: &Score,
    index: u32,
    clip: *const Arc<Clip>,
) -> bool {
    let Some(part) = previous.parts.get(index as usize) else {
        return false;
    };
    if score.info.length != previous.info.length
        || score.info.bpm != previous.info.bpm
        || strip.identity != part.strip.identity
    {
        return false;
    }
    score.push(
        strip,
        part.events.clone(),
        part.points.clone(),
        clip.as_ref().cloned(),
    )
}
#[no_mangle]
pub unsafe extern "C" fn orb_score_free(ptr: *mut Score) {
    drop(Box::from_raw(ptr));
}
#[no_mangle]
pub extern "C" fn orb_device_create(bank: &Arc<Bank>) -> *mut Device {
    Box::into_raw(Box::new(Device::new(bank.clone())))
}
#[no_mangle]
pub unsafe extern "C" fn orb_device_free(d: *mut Device) {
    drop(Box::from_raw(d));
}
#[no_mangle]
pub unsafe extern "C" fn orb_publish(d: &Device, p: *mut Score) {
    d.publish(Box::from_raw(p));
}
#[no_mangle]
pub extern "C" fn orb_collect(d: &Device) {
    d.collect();
}
#[no_mangle]
pub extern "C" fn orb_play(d: &Device, v: bool) {
    d.controls.playing.store(v, Release)
}
#[no_mangle]
pub extern "C" fn orb_playing(d: &Device) -> bool {
    d.controls.playing.load(Acquire)
}
#[no_mangle]
pub extern "C" fn orb_loop(d: &Device, v: bool) {
    d.controls.looping.store(v, Release)
}
#[no_mangle]
pub extern "C" fn orb_click(d: &Device, v: bool) {
    d.controls.click.store(v, Release)
}
#[no_mangle]
pub extern "C" fn orb_seek(d: &Device, v: u32) {
    d.controls.transport_host.store(0, Release);
    d.controls.seek.store(v, Release)
}
#[no_mangle]
pub extern "C" fn orb_transport_host(d: &Device) -> u64 {
    d.controls.transport_host.load(Acquire)
}
#[no_mangle]
pub extern "C" fn orb_position(d: &Device) -> u32 {
    let s = d.controls.seek.load(Acquire);
    if s != u32::MAX {
        s
    } else {
        d.controls.position.load(Acquire)
    }
}
#[no_mangle]
pub extern "C" fn orb_meter(d: &Device, index: u32) -> f32 {
    d.controls
        .meters
        .get(index as usize)
        .map(|p| f32::from_bits(p.swap(0, Relaxed)))
        .unwrap_or(0.)
}
#[no_mangle]
pub extern "C" fn orb_key(d: &Device, sound: u32, key: u32, velocity: u32, samples: bool) {
    let (Some(sound), Some(slot)) = (Sound::from_id(sound), d.controls.notes.get(key as usize))
    else {
        return;
    };
    let event = if velocity == 0 {
        KeyEvent::Off
    } else {
        KeyEvent::On {
            sound,
            velocity: velocity.min(127),
            samples,
        }
    };
    slot.store(event.pack(), Release)
}
#[no_mangle]
pub unsafe extern "C" fn orb_render(d: &Device, l: *mut f32, r: *mut f32, n: u32, host: u64) {
    if n == 0 {
        return;
    }
    d.process(
        std::slice::from_raw_parts_mut(l, n as usize),
        std::slice::from_raw_parts_mut(r, n as usize),
        host,
        None,
    );
}
#[no_mangle]
pub extern "C" fn orb_latency() -> u32 {
    master::latency(RATE) as u32
}

#[no_mangle]
pub extern "C" fn orb_stems_create(tracks: u32) -> *mut Stems {
    if !(1..=TRACKS).contains(&(tracks as usize)) {
        return null_mut();
    }
    Box::into_raw(Box::new(Stems::new(tracks as usize)))
}
#[no_mangle]
pub unsafe extern "C" fn orb_stems_free(tap: *mut Stems) {
    if !tap.is_null() {
        drop(Box::from_raw(tap));
    }
}
#[no_mangle]
pub unsafe extern "C" fn orb_stems_render(d: &Device, tap: &mut Stems, n: u32) -> bool {
    let n = n as usize;
    if !(1..=STEM_FRAMES).contains(&n) {
        return false;
    }
    let mut l = [0.; STEM_FRAMES];
    let mut r = [0.; STEM_FRAMES];
    d.process(&mut l[..n], &mut r[..n], 0, Some(tap))
}
#[no_mangle]
pub extern "C" fn orb_stems_channel(tap: &Stems, index: u32, right: bool) -> *const f32 {
    tap.read(index as usize, right)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::sound::SOUNDS;
    use crate::testing::peak;
    use std::alloc::{GlobalAlloc, Layout, System};
    use std::cell::Cell;

    // Count heap operations exclusively on the current render test thread.
    // Other tests and their host-side score construction may run concurrently.
    struct HeapProbe;
    thread_local! {
        static WATCH: Cell<bool> = const { Cell::new(false) };
        static COUNT: Cell<usize> = const { Cell::new(0) };
    }
    #[global_allocator]
    static ALLOCATOR: HeapProbe = HeapProbe;
    fn mark() {
        if WATCH.get() {
            COUNT.set(COUNT.get() + 1);
        }
    }
    unsafe impl GlobalAlloc for HeapProbe {
        unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
            mark();
            System.alloc(layout)
        }
        unsafe fn dealloc(&self, ptr: *mut u8, layout: Layout) {
            mark();
            System.dealloc(ptr, layout);
        }
    }

    #[test]
    fn callback_uses_no_heap_for_any_voice_or_transport_change() {
        let mut left = [0.; 512];
        let mut right = left;
        let zone = SampleZone {
            key: 60,
            velocity: 64,
            offset: 0,
            length: 512,
            loop_at: 8,
            cents: 0.,
        };
        let mut recorded = Bank::default();
        for id in 0..SOUNDS.len() {
            assert!(recorded.insert(id, &[0.1; 512], &[], &[zone]));
        }
        let devices = [Bank::default(), recorded].map(|bank| Device::new(bank.into()));
        COUNT.set(0);
        let everything = devices
            .iter()
            .flat_map(|dev| (0..).zip(SOUNDS).map(move |(id, sound)| (dev, id, sound)));
        for (dev, id, sound) in everything {
            let mut score = song(sound);
            let part = &mut score.parts[0];
            part.points = [(0, 105), (48, 112), (-33, 78)]
                .map(|(cents, pressure)| ExpressionPoint { cents, pressure })
                .into();
            Arc::make_mut(&mut part.events)[0].point_count = 3;
            part.strip.phaser = 0.6;
            part.strip.rotary = 0.5;
            dev.publish(score);
            orb_seek(dev, 0);
            orb_play(dev, true);
            // More keys than voices.
            for key in 40..100 {
                orb_key(dev, id, key, 68, true);
            }
            WATCH.set(true);
            for _ in 0..6 {
                unsafe { dev.process(&mut left, &mut right, 0, None) };
            }
            orb_play(dev, false);
            for key in 40..100 {
                orb_key(dev, id, key, 0, true);
            }
            unsafe { dev.process(&mut left, &mut right, 0, None) };
            WATCH.set(false);
            assert_eq!(
                COUNT.get(),
                0,
                "unexpected heap activity on instrument {id}"
            );
        }
    }

    #[test]
    fn quietest_grand_piano_key_is_not_note_off() {
        let [held, released] = [false, true].map(|release| {
            let dev = Device::new(Arc::default());
            let loudest = || {
                let (mut l, mut r) = ([0.; 4800], [0.; 4800]);
                unsafe { dev.process(&mut l, &mut r, 0, None) };
                peak(&l)
            };
            orb_key(&dev, 0, 60, 1, false);
            assert!(loudest() > 1e-5);
            if release {
                orb_key(&dev, 0, 60, 0, false);
            }
            loudest();
            loudest()
        });
        assert!(released < 0.2 * held, "{released} {held}");
    }

    #[test]
    fn invalid_curve_is_refused_before_publish() {
        let mut s = song(Sound::Grand);
        let mut note = s.parts[0].events[0];
        note.point_start = u32::MAX;
        note.point_count = 2;
        let points = [ExpressionPoint {
            cents: 0,
            pressure: 100,
        }; 2];
        assert!(!unsafe {
            orb_score_append(
                &mut s,
                StripSettings::default(),
                &note,
                1,
                points.as_ptr(),
                2,
                std::ptr::null(),
            )
        });
        assert_eq!(s.parts.len(), 1);
    }
    #[test]
    fn seeking_does_not_resurrect_a_previous_soundboard() {
        for sound in [Sound::Grand, Sound::Gospel, Sound::Crunch] {
            let dev = Device::new(Arc::default());
            let mut lead = song(sound);
            lead.info.length = 60000;
            Arc::make_mut(&mut lead.parts[0].events)[1].length = 12000;
            dev.publish(lead);
            orb_play(&dev, true);
            let mut l = [0.; 2048];
            let mut r = l;
            unsafe { dev.process(&mut l, &mut r, 0, None) };
            assert!(l.iter().any(|x| x.abs() > 0.0001));
            let previous = [l[2047], r[2047]];
            orb_seek(&dev, 35000);
            unsafe { dev.process(&mut l, &mut r, 0, None) };
            assert_eq!(previous, [l[0], r[0]]);
            assert!(l[144..].iter().chain(&r[144..]).all(|x| x.abs() < 1e-8));
        }
    }

    #[test]
    fn a_seek_forgets_the_previous_sound() {
        let run = |dev: &Device, sound| {
            dev.publish(song(sound));
            orb_seek(dev, 0);
            orb_play(dev, true);
            let (mut l, mut r) = ([0.; 2048], [0.; 2048]);
            unsafe { dev.process(&mut l, &mut r, 0, None) };
            // The beginning still fades the old output out.
            l[144..].to_vec()
        };
        for sound in [Sound::Distortion, Sound::Tine] {
            let expected = run(&Device::new(Arc::default()), sound);
            let dev = Device::new(Arc::default());
            run(&dev, Sound::Distortion);
            assert_eq!(expected, run(&dev, sound), "{sound:?}");
        }
    }

    #[test]
    fn clock_follows_first_sample_of_play_and_seek() {
        let dev = Device::new(Arc::default());
        dev.publish(song(Sound::Grand));
        orb_play(&dev, true);
        let mut l = [0.; 256];
        let mut r = l;
        unsafe { dev.process(&mut l, &mut r, 123, None) };
        assert_eq!(orb_transport_host(&dev), 123);
        unsafe { dev.process(&mut l, &mut r, 456, None) };
        assert_eq!(orb_transport_host(&dev), 123);
        orb_seek(&dev, 797);
        assert_eq!(orb_transport_host(&dev), 0);
        unsafe { dev.process(&mut l, &mut r, 567, None) };
        assert_eq!(orb_transport_host(&dev), 567);
        assert_eq!(orb_position(&dev), 797 + 256);
    }
    #[test]
    fn stop_declicks_across_short_callbacks() {
        let dev = Device::new(Arc::default());
        dev.publish(song(Sound::Grand));
        orb_play(&dev, true);
        let mut l = [0.; 2048];
        let mut r = l;
        unsafe { dev.process(&mut l, &mut r, 0, None) };
        let before = l[2047];
        assert!(before.abs() > 1e-6);
        orb_play(&dev, false);
        for (a, b) in l.chunks_mut(32).zip(r.chunks_mut(32)) {
            unsafe { dev.process(a, b, 0, None) };
        }
        assert_eq!(before, l[0]);
        assert!(l[..144].windows(2).all(|p| p[0].abs() >= p[1].abs()));
        assert!(l[144..].iter().all(|v| *v == 0.));
    }

    #[test]
    fn reordering_tracks_preserves_sustains() {
        fn run(reorder: bool) -> Vec<f32> {
            let dev = Device::new(Arc::default());
            let pair = |swap| {
                let mut a = song(Sound::Grand);
                a.parts[0].strip.identity = 78;
                let mut other = song(Sound::Gospel);
                other.parts[0].strip.identity = 23;
                a.parts.append(&mut other.parts);
                if swap {
                    a.parts.reverse();
                }
                a
            };
            dev.publish(pair(false));
            orb_play(&dev, true);
            let mut l = [0.; 1251];
            let mut r = l;
            unsafe { dev.process(&mut l, &mut r, 0, None) };
            dev.publish(pair(reorder));
            unsafe { dev.process(&mut l, &mut r, 0, None) };
            l.to_vec()
        }
        let a = run(false);
        let b = run(true);
        assert!(a.iter().any(|x| x.abs() > 0.01));
        assert_eq!(a, b);
    }

    fn song(sound: Sound) -> Box<Score> {
        let mut s = Box::<Score>::default();
        s.info.length = 2387;
        assert!(s.push(
            StripSettings {
                sound: sound as u32,
                ..StripSettings::default()
            },
            Arc::from([
                ScoreEvent {
                    point_start: 0,
                    point_count: 0,
                    frame: 13,
                    pitch: 65,
                    length: 1731,
                    velocity: 0.87,
                    seed: 1,
                },
                ScoreEvent {
                    point_start: 0,
                    point_count: 0,
                    frame: 876,
                    pitch: 70,
                    length: 1478,
                    velocity: 0.76,
                    seed: 2,
                },
            ]),
            Arc::from([]),
            None,
        ));
        s
    }
    #[test]
    fn offline_tap_shares_the_bus_envelope_without_printing_dry_audio_to_fx() {
        let device = Device::new(Arc::new(Bank::default()));
        let mut score = song(Sound::Lead);
        for id in 1..18 {
            let other = song(Sound::Lead);
            let mut strip = other.parts.into_iter().next().unwrap();
            strip.strip.identity = id;
            score.parts.push(strip);
        }
        // Identical voices drive the linked compressor and limiter. With all
        // sends closed, the shared return should null even in gain reduction.
        for part in &mut score.parts {
            part.strip.reverb = 0.;
            part.strip.delay = 0.;
            part.strip.level = 1.0;
        }
        let count = score.parts.len();
        device.publish(score);
        orb_play(&device, true);
        let mut tap = Stems::new(count);
        let mut bad = Stems::new(count - 1);
        assert!(orb_stems_create(0).is_null());
        assert!(orb_stems_create(TRACKS as u32 + 1).is_null());
        assert!(orb_stems_channel(&tap, 19, false).is_null());
        assert!(!unsafe { orb_stems_render(&device, &mut bad, 97) });
        assert!(!unsafe { orb_stems_render(&device, &mut tap, STEM_FRAMES as u32 + 1) });
        let mut maximum = 0.0_f32;
        let mut residual = 0.0_f32;
        for _ in 0..4 {
            for n in [37usize, STEM_FRAMES, 289, 353, 1, 293] {
                assert!(unsafe { orb_stems_render(&device, &mut tap, n as u32) });
                for side in [true, false] {
                    let one = unsafe { std::slice::from_raw_parts(tap.read(0, side), n) };
                    let wet = unsafe { std::slice::from_raw_parts(tap.read(count, side), n) };
                    for (x, w) in one.iter().zip(wet) {
                        maximum = maximum.max(x.abs());
                        residual = residual.max(w.abs());
                    }
                }
            }
        }
        assert!(maximum > 0.01 && maximum < 0.05, "one lane {maximum}");
        assert!(residual < 1e-6, "unexpected FX signal {residual}");
    }

    #[test]
    fn a_reused_pattern_outlives_the_previous_score() {
        let play = |score| {
            let dev = Device::new(Arc::default());
            dev.publish(score);
            orb_play(&dev, true);
            let (mut l, mut r) = ([0.; 2048], [0.; 2048]);
            unsafe { dev.process(&mut l, &mut r, 0, None) };
            l
        };
        let previous = song(Sound::Grand);
        let mut expected = previous.clone();
        expected.parts[0].strip.level = 0.21;
        let strip = expected.parts[0].strip;
        let mut next = Box::<Score>::default();
        unsafe {
            // The frames of another length or tempo do not fit.
            for (length, bpm) in [(2388, 120.), (2387, 90.)] {
                (next.info.length, next.info.bpm) = (length, bpm);
                assert!(!orb_score_reuse(&mut next, strip, &previous, 0, null_mut()));
            }
            next.info = previous.info;
            assert!(orb_score_reuse(&mut next, strip, &previous, 0, null_mut()));
        }
        drop(previous);
        let heard = play(next);
        assert!(peak(&heard) > 0.001);
        assert_eq!(heard, play(expected));
    }
    #[test]
    fn block_size_does_not_change_the_timeline() {
        fn run(chunk: usize) -> Vec<f32> {
            let dev = Device::new(Arc::default());
            dev.publish(song(Sound::Tine));
            orb_play(&dev, true);
            let mut l = vec![0.; 11456];
            let mut r = l.clone();
            for (x, y) in l.chunks_mut(chunk).zip(r.chunks_mut(chunk)) {
                unsafe {
                    dev.process(x, y, 0, None);
                }
            }
            assert_eq!(orb_position(&dev), 11456 % 2387);
            assert!(l.iter().all(|v| v.is_finite()) && l.iter().any(|v| v.abs() > 0.01));
            l
        }
        let x = run(127);
        let y = run(512);
        let delta = x
            .iter()
            .zip(y)
            .map(|(a, b)| (a - b).abs())
            .fold(0., f32::max);
        assert!(delta < 0.00001, "{delta}");
    }
    #[test]
    fn concurrent_exchange_and_transport() {
        let dev = Device::new(Arc::default());
        orb_play(&dev, true);
        std::thread::scope(|s| {
            s.spawn(|| {
                for i in 0..2500 {
                    dev.publish(song(SOUNDS[i as usize % SOUNDS.len()]));
                    if i % 7 == 0 {
                        orb_seek(&dev, i * 9)
                    }
                    orb_key(&dev, 0, 45, if i % 3 == 0 { 0 } else { 77 }, false)
                }
            });
            for _ in 0..500 {
                let mut l = [0.; 137];
                let mut r = l;
                unsafe { dev.process(&mut l, &mut r, 0, None) };
                assert!(l.iter().all(|v| v.is_finite() && v.abs() < 1.));
            }
        });
    }
}
