//! Four f32 lanes that the compiler keeps in one register. The order of the
//! operations is part of the sound: every lane follows plain IEEE rules.
use std::array::from_fn;
use std::ops::{Add, Mul, Sub};

#[derive(Clone, Copy)]
#[repr(transparent)]
pub struct F4([f32; 4]);

impl F4 {
    #[inline(always)]
    pub fn new(x: [f32; 4]) -> Self {
        Self(x)
    }
    #[inline(always)]
    pub fn splat(x: f32) -> Self {
        Self([x; 4])
    }
    #[inline(always)]
    pub fn load(x: &[f32]) -> Self {
        Self(*x.first_chunk().unwrap())
    }
    #[inline(always)]
    pub fn store(self, x: &mut [f32]) {
        *x.first_chunk_mut().unwrap() = self.0;
    }
    #[inline(always)]
    pub fn first(self) -> f32 {
        self.0[0]
    }
    #[inline(always)]
    pub fn second(self) -> f32 {
        self.0[1]
    }
    #[inline(always)]
    pub fn third(self) -> f32 {
        self.0[2]
    }
    #[inline(always)]
    pub fn fourth(self) -> f32 {
        self.0[3]
    }
    #[inline(always)]
    fn zip(self, other: Self, f: impl Fn(f32, f32) -> f32) -> Self {
        Self(from_fn(|i| f(self.0[i], other.0[i])))
    }
    // Unlike f32::min and f32::max, both keep the first of two equal zeros.
    #[inline(always)]
    pub fn min(self, other: Self) -> Self {
        self.zip(other, |a, b| if b < a { b } else { a })
    }
    #[inline(always)]
    pub fn max(self, other: Self) -> Self {
        self.zip(other, |a, b| if a < b { b } else { a })
    }
    #[inline(always)]
    pub fn abs(self) -> Self {
        Self(self.0.map(f32::abs))
    }
    #[inline(always)]
    pub fn floor(self) -> Self {
        Self(self.0.map(f32::floor))
    }
    #[inline(always)]
    pub fn recip(self) -> Self {
        Self(self.0.map(|x| 1. / x))
    }
    #[inline(always)]
    pub fn sums(self, other: Self) -> Self {
        let sum = |x: [f32; 4]| (x[0] + x[2]) + (x[1] + x[3]);
        let (a, b) = (sum(self.0), sum(other.0));
        Self([a, b, a, b])
    }
    #[inline(always)]
    pub fn transpose(rows: [Self; 4]) -> [Self; 4] {
        from_fn(|i| Self(rows.map(|row| row.0[i])))
    }
    #[inline(always)]
    pub fn step(&mut self, dx: Self) -> Self {
        *self = self.zip(dx, |x, dx| {
            let next = x + dx;
            if next >= 1. {
                next - 1.
            } else {
                next
            }
        });
        *self
    }
}
impl Add for F4 {
    type Output = Self;
    #[inline(always)]
    fn add(self, other: Self) -> Self {
        self.zip(other, |a, b| a + b)
    }
}
impl Sub for F4 {
    type Output = Self;
    #[inline(always)]
    fn sub(self, other: Self) -> Self {
        self.zip(other, |a, b| a - b)
    }
}
impl Mul for F4 {
    type Output = Self;
    #[inline(always)]
    fn mul(self, other: Self) -> Self {
        self.zip(other, |a, b| a * b)
    }
}
