//! Partitioned overlap-save frequency-domain convolution for mono 1024-sample
//! `chad.dll` reverb streams.

use super::fft::{
    CFFT_HALF, FFT_SIZE, HALF_BINS, IFFT_SCALE, Spectrum, bit_reverse_swap, c2r_pack, fft_plan,
    fft1024, pack_zero_padded_input, r2c_unpack,
};
use super::{BLOCK_SIZE, CONVOLUTION, StreamDesc};

const IR_SENTINEL: u32 = 0xFFFF_ACE1;

/// Circular ring index `delay` partitions behind `head` (`0 <= delay < len`).
#[inline(always)]
fn ring_slot(head: usize, len: usize, delay: usize) -> usize {
    debug_assert!(head < len && delay < len);
    if head >= delay {
        head - delay
    } else {
        head + len - delay
    }
}

#[inline(always)]
fn ring_next(head: usize, len: usize) -> usize {
    debug_assert!(head < len);
    if head + 1 == len { 0 } else { head + 1 }
}

/// Scalar initial complex multiply: `dst = x * h` over `HALF_BINS`.
#[inline]
fn cmul_init_scalar(dst: &mut Spectrum, x: &Spectrum, h: &Spectrum) {
    for b in 0..HALF_BINS {
        dst.re[b] = x.re[b] * h.re[b] - x.im[b] * h.im[b];
        dst.im[b] = x.re[b] * h.im[b] + x.im[b] * h.re[b];
    }
}

/// Scalar complex multiply-accumulate: `dst += x * h` over `HALF_BINS`.
#[inline]
fn cmac_accumulate_scalar(dst: &mut Spectrum, x: &Spectrum, h: &Spectrum) {
    for b in 0..HALF_BINS {
        dst.re[b] += x.re[b] * h.re[b] - x.im[b] * h.im[b];
        dst.im[b] += x.re[b] * h.im[b] + x.im[b] * h.re[b];
    }
}

#[cfg(target_arch = "x86_64")]
#[target_feature(enable = "avx2", enable = "fma")]
unsafe fn cmul_init_avx2(dst: &mut Spectrum, x: &Spectrum, h: &Spectrum) {
    use std::arch::x86_64::*;
    const _: () = assert!(HALF_BINS.is_multiple_of(16));
    let (dre, dim) = (dst.re.as_mut_ptr(), dst.im.as_mut_ptr());
    let (xre, xim) = (x.re.as_ptr(), x.im.as_ptr());
    let (hre, him) = (h.re.as_ptr(), h.im.as_ptr());
    let mut i = 0usize;
    // SAFETY: `Spectrum` is `#[repr(C, align(32))]` with `HALF_BINS == 1024`
    // (multiple of 16), so every aligned 8-float load/store is in bounds.
    unsafe {
        while i < HALF_BINS {
            let xr0 = _mm256_load_ps(xre.add(i));
            let xi0 = _mm256_load_ps(xim.add(i));
            let hr0 = _mm256_load_ps(hre.add(i));
            let hi0 = _mm256_load_ps(him.add(i));

            let xr1 = _mm256_load_ps(xre.add(i + 8));
            let xi1 = _mm256_load_ps(xim.add(i + 8));
            let hr1 = _mm256_load_ps(hre.add(i + 8));
            let hi1 = _mm256_load_ps(him.add(i + 8));

            let re0 = _mm256_fmsub_ps(xr0, hr0, _mm256_mul_ps(xi0, hi0));
            let im0 = _mm256_fmadd_ps(xr0, hi0, _mm256_mul_ps(xi0, hr0));
            let re1 = _mm256_fmsub_ps(xr1, hr1, _mm256_mul_ps(xi1, hi1));
            let im1 = _mm256_fmadd_ps(xr1, hi1, _mm256_mul_ps(xi1, hr1));

            _mm256_store_ps(dre.add(i), re0);
            _mm256_store_ps(dim.add(i), im0);
            _mm256_store_ps(dre.add(i + 8), re1);
            _mm256_store_ps(dim.add(i + 8), im1);
            i += 16;
        }
    }
}

#[cfg(target_arch = "x86_64")]
#[target_feature(enable = "avx2", enable = "fma")]
unsafe fn cmac_accumulate_avx2(dst: &mut Spectrum, x: &Spectrum, h: &Spectrum) {
    use std::arch::x86_64::*;
    const _: () = assert!(HALF_BINS.is_multiple_of(16));
    let (dre, dim) = (dst.re.as_mut_ptr(), dst.im.as_mut_ptr());
    let (xre, xim) = (x.re.as_ptr(), x.im.as_ptr());
    let (hre, him) = (h.re.as_ptr(), h.im.as_ptr());
    let mut i = 0usize;
    // SAFETY: `Spectrum` is `#[repr(C, align(32))]` with `HALF_BINS == 1024`
    // (multiple of 16), so every aligned 8-float load/store is in bounds.
    unsafe {
        while i < HALF_BINS {
            let mut ar0 = _mm256_load_ps(dre.add(i));
            let mut ai0 = _mm256_load_ps(dim.add(i));
            let xr0 = _mm256_load_ps(xre.add(i));
            let xi0 = _mm256_load_ps(xim.add(i));
            let hr0 = _mm256_load_ps(hre.add(i));
            let hi0 = _mm256_load_ps(him.add(i));

            let mut ar1 = _mm256_load_ps(dre.add(i + 8));
            let mut ai1 = _mm256_load_ps(dim.add(i + 8));
            let xr1 = _mm256_load_ps(xre.add(i + 8));
            let xi1 = _mm256_load_ps(xim.add(i + 8));
            let hr1 = _mm256_load_ps(hre.add(i + 8));
            let hi1 = _mm256_load_ps(him.add(i + 8));

            ar0 = _mm256_fmadd_ps(xr0, hr0, ar0);
            ar0 = _mm256_fnmadd_ps(xi0, hi0, ar0);
            ai0 = _mm256_fmadd_ps(xr0, hi0, ai0);
            ai0 = _mm256_fmadd_ps(xi0, hr0, ai0);

            ar1 = _mm256_fmadd_ps(xr1, hr1, ar1);
            ar1 = _mm256_fnmadd_ps(xi1, hi1, ar1);
            ai1 = _mm256_fmadd_ps(xr1, hi1, ai1);
            ai1 = _mm256_fmadd_ps(xi1, hr1, ai1);

            _mm256_store_ps(dre.add(i), ar0);
            _mm256_store_ps(dim.add(i), ai0);
            _mm256_store_ps(dre.add(i + 8), ar1);
            _mm256_store_ps(dim.add(i + 8), ai1);
            i += 16;
        }
    }
}

#[inline(always)]
fn has_avx2_fma() -> bool {
    #[cfg(target_arch = "x86_64")]
    {
        std::arch::is_x86_feature_detected!("avx2") && std::arch::is_x86_feature_detected!("fma")
    }
    #[cfg(not(target_arch = "x86_64"))]
    {
        false
    }
}

pub(super) struct ConvolutionState {
    ir_partitions: Vec<Spectrum>,
    num_partitions: usize,
    ring: Vec<Spectrum>,
    ring_head: usize,
    fft_buf: Box<Spectrum>,
}

impl ConvolutionState {
    /// Parses a partitioned frequency-domain IR for mono 1024-sample convolution.
    pub(super) fn from_desc(desc: &StreamDesc) -> Option<Self> {
        let (kind, frames, channels, ir_floats, ir) = (
            desc.kind,
            desc.frames,
            desc.channels,
            desc.ir_floats,
            desc.ir,
        );
        if kind != CONVOLUTION || channels != 1 || frames != BLOCK_SIZE as u32 || ir.is_null() {
            return None;
        }
        let mut num_partitions = (ir_floats as usize) / FFT_SIZE;
        if num_partitions == 0 {
            return None;
        }
        // The title's IR is f32-aligned, the same contract as Command.input/output.
        debug_assert!(ir.is_aligned());
        // SAFETY: num_partitions * FFT_SIZE floats of the title's, per StreamDesc.
        let ir_slice = unsafe { std::slice::from_raw_parts(ir, num_partitions * FFT_SIZE) };
        if ir_slice[(num_partitions - 1) * FFT_SIZE].to_bits() == IR_SENTINEL {
            num_partitions -= 1;
        }
        if num_partitions == 0 {
            return None;
        }
        let mut ir_partitions = Vec::with_capacity(num_partitions);
        for p in 0..num_partitions {
            let part = &ir_slice[p * FFT_SIZE..(p + 1) * FFT_SIZE];
            let mut spec = Spectrum::ZERO;
            for b in 0..HALF_BINS {
                spec.re[b] = part[2 * b];
                spec.im[b] = part[2 * b + 1];
            }
            ir_partitions.push(spec);
        }
        Some(Self {
            ir_partitions,
            num_partitions,
            ring: vec![Spectrum::ZERO; num_partitions],
            ring_head: 0,
            fft_buf: Box::new(Spectrum::ZERO),
        })
    }

    pub(super) fn process(&mut self, input: &[f32], output: &mut [f32], gains: [f32; 2]) {
        let input: &[f32; BLOCK_SIZE] = input[..BLOCK_SIZE].try_into().unwrap();
        let output: &mut [f32; BLOCK_SIZE] = (&mut output[..BLOCK_SIZE]).try_into().unwrap();

        // A sample that is not finite is silence: once in the spectra ring
        // it would turn every output sample to NaN for as many blocks as the
        // response has partitions.
        let mut clean = [0.0f32; BLOCK_SIZE];
        for (c, &s) in clean.iter_mut().zip(input) {
            *c = if s.is_finite() { s } else { 0.0 };
        }
        let plan = fft_plan();
        pack_zero_padded_input(&clean, &mut self.fft_buf, plan);
        fft1024::<false, true>(&mut self.fft_buf, plan);
        r2c_unpack(&self.fft_buf, &mut self.ring[self.ring_head], plan);

        let n = self.num_partitions;
        let head = self.ring_head;
        #[cfg(target_arch = "x86_64")]
        if has_avx2_fma() {
            // SAFETY: runtime AVX2 + FMA feature check succeeded above.
            unsafe {
                cmul_init_avx2(&mut self.fft_buf, &self.ring[head], &self.ir_partitions[0]);
                for k in 1..n {
                    let x_part = &self.ring[ring_slot(head, n, k)];
                    let ir_part = &self.ir_partitions[k];
                    cmac_accumulate_avx2(&mut self.fft_buf, x_part, ir_part);
                }
            }
        } else {
            cmul_init_scalar(&mut self.fft_buf, &self.ring[head], &self.ir_partitions[0]);
            for k in 1..n {
                let x_part = &self.ring[ring_slot(head, n, k)];
                let ir_part = &self.ir_partitions[k];
                cmac_accumulate_scalar(&mut self.fft_buf, x_part, ir_part);
            }
        }
        #[cfg(not(target_arch = "x86_64"))]
        {
            cmul_init_scalar(&mut self.fft_buf, &self.ring[head], &self.ir_partitions[0]);
            for k in 1..n {
                let x_part = &self.ring[ring_slot(head, n, k)];
                let ir_part = &self.ir_partitions[k];
                cmac_accumulate_scalar(&mut self.fft_buf, x_part, ir_part);
            }
        }
        self.ring_head = ring_next(head, n);

        c2r_pack(&mut self.fft_buf, plan);
        bit_reverse_swap(&mut self.fft_buf, plan);
        fft1024::<true, false>(&mut self.fft_buf, plan);

        let gain_start = gains[0];
        let gain_step = (gains[1] - gains[0]) / (BLOCK_SIZE as f32);
        for j in 0..CFFT_HALF {
            let i0 = 2 * j;
            let i1 = i0 + 1;
            let g0 = gain_start + gain_step * (i0 as f32);
            let g1 = gain_start + gain_step * (i1 as f32);
            output[i0] = self.fft_buf.re[CFFT_HALF + j] * IFFT_SCALE * g0;
            output[i1] = self.fft_buf.im[CFFT_HALF + j] * IFFT_SCALE * g1;
        }
    }
}

#[cfg(test)]
mod tests {
    use std::sync::OnceLock;

    use super::*;
    use crate::modules::dsp::test_desc;

    #[test]
    fn convolution_bin_scale_and_gain_ramp() {
        let mut ir = vec![0.0f32; FFT_SIZE];
        ir[2 * 4] = 1.0;

        let desc = test_desc(CONVOLUTION, BLOCK_SIZE as u32, 1, &ir);
        let mut conv = ConvolutionState::from_desc(&desc).expect("mono 1024 convolution");

        let mut input = vec![0.0f32; BLOCK_SIZE];
        input[0] = 1.0;
        let mut output = vec![0.0f32; BLOCK_SIZE];

        conv.process(&input, &mut output, [0.25, 0.75]);

        for (i, &sample) in output.iter().enumerate() {
            let n = (BLOCK_SIZE + i) as f32;
            let gain = 0.25 + 0.5 * (i as f32 / BLOCK_SIZE as f32);
            let expected = 2.0
                * (2.0 * std::f32::consts::PI * 4.0 * n / FFT_SIZE as f32).cos()
                * IFFT_SCALE
                * gain;
            assert!(
                (sample - expected).abs() < 1e-5,
                "sample {i}: got {sample}, expected {expected}"
            );
        }
    }

    #[test]
    fn ir_sentinel_skips_final_partition() {
        let mut ir = vec![0.0f32; 2 * FFT_SIZE];
        ir[FFT_SIZE] = f32::from_bits(IR_SENTINEL);
        ir[FFT_SIZE + 2 * 4] = 1.0;

        let desc = test_desc(CONVOLUTION, BLOCK_SIZE as u32, 1, &ir);
        let mut conv = ConvolutionState::from_desc(&desc).expect("1 valid partition remains");
        assert_eq!(conv.num_partitions, 1);

        let mut impulse = vec![0.0f32; BLOCK_SIZE];
        impulse[0] = 1.0;
        let zeros = vec![0.0f32; BLOCK_SIZE];
        let mut output = vec![1.0f32; BLOCK_SIZE];

        conv.process(&impulse, &mut output, [1.0, 1.0]);
        assert!(output.iter().all(|&s| s.abs() < 1e-6));

        conv.process(&zeros, &mut output, [1.0, 1.0]);
        assert!(output.iter().all(|&s| s.abs() < 1e-6));

        let mut only_sentinel = vec![0.0f32; FFT_SIZE];
        only_sentinel[0] = f32::from_bits(IR_SENTINEL);
        let empty_desc = test_desc(CONVOLUTION, BLOCK_SIZE as u32, 1, &only_sentinel);
        assert!(ConvolutionState::from_desc(&empty_desc).is_none());
    }

    #[test]
    fn non_finite_input_is_silence() {
        let mut ir = vec![0.0f32; 2 * FFT_SIZE];
        ir[2 * 4] = 1.0;
        ir[FFT_SIZE + 2 * 7] = 0.5;
        let desc = test_desc(CONVOLUTION, BLOCK_SIZE as u32, 1, &ir);
        let mut dirty = ConvolutionState::from_desc(&desc).unwrap();
        let mut clean = ConvolutionState::from_desc(&desc).unwrap();

        let mut input = vec![0.0f32; BLOCK_SIZE];
        input[0] = 1.0;
        input[100] = 0.25;
        let mut bad = input.clone();
        bad[7] = f32::NAN;
        bad[8] = f32::INFINITY;
        bad[9] = f32::NEG_INFINITY;
        let zeros = vec![0.0f32; BLOCK_SIZE];
        let (mut a, mut b) = (vec![0.0f32; BLOCK_SIZE], vec![0.0f32; BLOCK_SIZE]);
        // The block itself, then the blocks it stays in (the ring, for the
        // second partition).
        let blocks = [
            (&bad, &input),
            (&zeros, &zeros),
            (&zeros, &zeros),
            (&zeros, &zeros),
        ];
        for (block, (d, c)) in blocks.into_iter().enumerate() {
            dirty.process(d, &mut a, [1.0, 1.0]);
            clean.process(c, &mut b, [1.0, 1.0]);
            assert!(a.iter().all(|s| s.is_finite()), "block {block}: not finite");
            assert_eq!(a, b, "block {block}");
        }
    }

    #[test]
    fn spectrum_ring_delays_by_partition() {
        let mut ir = vec![0.0f32; 2 * FFT_SIZE];
        ir[FFT_SIZE + 2 * 4] = 1.0;

        let desc = test_desc(CONVOLUTION, BLOCK_SIZE as u32, 1, &ir);
        let mut conv = ConvolutionState::from_desc(&desc).expect("2-partition convolution");

        let mut impulse = vec![0.0f32; BLOCK_SIZE];
        impulse[0] = 1.0;
        let zeros = vec![0.0f32; BLOCK_SIZE];
        let mut output = vec![0.0f32; BLOCK_SIZE];

        conv.process(&impulse, &mut output, [1.0, 1.0]);
        assert!(output.iter().all(|&s| s.abs() < 1e-6));

        conv.process(&zeros, &mut output, [1.0, 1.0]);
        for (i, &sample) in output.iter().enumerate() {
            let n = (BLOCK_SIZE + i) as f32;
            let expected =
                2.0 * (2.0 * std::f32::consts::PI * 4.0 * n / FFT_SIZE as f32).cos() * IFFT_SCALE;
            assert!(
                (sample - expected).abs() < 1e-5,
                "delayed sample {i}: got {sample}, expected {expected}"
            );
        }

        conv.process(&zeros, &mut output, [1.0, 1.0]);
        assert!(output.iter().all(|&s| s.abs() < 1e-6));
    }

    #[cfg(target_arch = "x86_64")]
    #[test]
    fn avx2_cmul_and_cmac_match_scalar() {
        if !has_avx2_fma() {
            return;
        }
        let mut rng = 0x1234_5678_9ABC_DEF0_u64;
        let mut x0 = Spectrum::ZERO;
        let mut h0 = Spectrum::ZERO;
        let mut x1 = Spectrum::ZERO;
        let mut h1 = Spectrum::ZERO;
        for b in 0..HALF_BINS {
            x0.re[b] = next_rand_f32(&mut rng);
            x0.im[b] = next_rand_f32(&mut rng);
            h0.re[b] = next_rand_f32(&mut rng);
            h0.im[b] = next_rand_f32(&mut rng);
            x1.re[b] = next_rand_f32(&mut rng);
            x1.im[b] = next_rand_f32(&mut rng);
            h1.re[b] = next_rand_f32(&mut rng);
            h1.im[b] = next_rand_f32(&mut rng);
        }
        let mut scalar = Spectrum::ZERO;
        let mut avx2 = Spectrum::ZERO;
        cmul_init_scalar(&mut scalar, &x0, &h0);
        cmac_accumulate_scalar(&mut scalar, &x1, &h1);
        // SAFETY: checked `has_avx2_fma()` above.
        unsafe {
            cmul_init_avx2(&mut avx2, &x0, &h0);
            cmac_accumulate_avx2(&mut avx2, &x1, &h1);
        }
        for b in 0..HALF_BINS {
            assert!(
                (scalar.re[b] - avx2.re[b]).abs() < 1e-5,
                "re mismatch at bin {b}: scalar={} avx2={}",
                scalar.re[b],
                avx2.re[b]
            );
            assert!(
                (scalar.im[b] - avx2.im[b]).abs() < 1e-5,
                "im mismatch at bin {b}: scalar={} avx2={}",
                scalar.im[b],
                avx2.im[b]
            );
        }
    }

    /// Upstream `origin/main` (`#1585`) split-SoA 2048-point radix-2 FFT and
    /// partitioned convolution, kept as both numerical oracle and release
    /// benchmark baseline.
    struct RefFftPlan {
        bit_rev: [u16; FFT_SIZE],
        fwd_re: Vec<f32>,
        fwd_im: Vec<f32>,
        inv_re: Vec<f32>,
        inv_im: Vec<f32>,
    }

    fn ref_fft_plan() -> &'static RefFftPlan {
        static PLAN: OnceLock<RefFftPlan> = OnceLock::new();
        PLAN.get_or_init(|| {
            const REF_LOG2: u32 = FFT_SIZE.trailing_zeros();
            let mut bit_rev = [0u16; FFT_SIZE];
            let shift = u16::BITS - REF_LOG2;
            for (i, slot) in bit_rev.iter_mut().enumerate() {
                *slot = (i as u16).reverse_bits() >> shift;
            }
            let mut fwd_re = Vec::with_capacity(FFT_SIZE - 1);
            let mut fwd_im = Vec::with_capacity(FFT_SIZE - 1);
            let mut inv_re = Vec::with_capacity(FFT_SIZE - 1);
            let mut inv_im = Vec::with_capacity(FFT_SIZE - 1);
            for stage in 0..REF_LOG2 {
                let half = 1usize << stage;
                let len = (half << 1) as f64;
                for k in 0..half {
                    let angle = 2.0 * std::f64::consts::PI * (k as f64) / len;
                    let (sin, cos) = angle.sin_cos();
                    let (c, s) = (cos as f32, sin as f32);
                    fwd_re.push(c);
                    fwd_im.push(-s);
                    inv_re.push(c);
                    inv_im.push(s);
                }
            }
            RefFftPlan {
                bit_rev,
                fwd_re,
                fwd_im,
                inv_re,
                inv_im,
            }
        })
    }

    #[inline(always)]
    fn ref_fft_butterfly_block(
        are: &mut [f32],
        aim: &mut [f32],
        bre: &mut [f32],
        bim: &mut [f32],
        wr: &[f32],
        wi: &[f32],
    ) {
        let len = are
            .len()
            .min(aim.len())
            .min(bre.len())
            .min(bim.len())
            .min(wr.len())
            .min(wi.len());
        let are = &mut are[..len];
        let aim = &mut aim[..len];
        let bre = &mut bre[..len];
        let bim = &mut bim[..len];
        let wr = &wr[..len];
        let wi = &wi[..len];
        for k in 0..len {
            let (ar, ai) = (are[k], aim[k]);
            let (br, bi) = (bre[k], bim[k]);
            let (cr, ci) = (wr[k], wi[k]);
            let tr = br * cr - bi * ci;
            let ti = br * ci + bi * cr;
            are[k] = ar + tr;
            aim[k] = ai + ti;
            bre[k] = ar - tr;
            bim[k] = ai - ti;
        }
    }

    fn ref_fft(re: &mut [f32; FFT_SIZE], im: &mut [f32; FFT_SIZE], inverse: bool) {
        const REF_LOG2: u32 = FFT_SIZE.trailing_zeros();
        let plan = ref_fft_plan();
        for i in 0..FFT_SIZE {
            let j = plan.bit_rev[i] as usize;
            if i < j {
                re.swap(i, j);
                im.swap(i, j);
            }
        }
        let (tw_re, tw_im) = if inverse {
            (plan.inv_re.as_slice(), plan.inv_im.as_slice())
        } else {
            (plan.fwd_re.as_slice(), plan.fwd_im.as_slice())
        };
        for (rc, ic) in re.chunks_exact_mut(2).zip(im.chunks_exact_mut(2)) {
            let (ar, br) = (rc[0], rc[1]);
            let (ai, bi) = (ic[0], ic[1]);
            rc[0] = ar + br;
            rc[1] = ar - br;
            ic[0] = ai + bi;
            ic[1] = ai - bi;
        }
        let (c0r, c0i, c1r, c1i) = (tw_re[1], tw_im[1], tw_re[2], tw_im[2]);
        for (rc, ic) in re.chunks_exact_mut(4).zip(im.chunks_exact_mut(4)) {
            let (t0r, t0i) = (rc[2] * c0r - ic[2] * c0i, rc[2] * c0i + ic[2] * c0r);
            let (t1r, t1i) = (rc[3] * c1r - ic[3] * c1i, rc[3] * c1i + ic[3] * c1r);
            let (a0r, a0i, a1r, a1i) = (rc[0], ic[0], rc[1], ic[1]);
            rc[0] = a0r + t0r;
            ic[0] = a0i + t0i;
            rc[2] = a0r - t0r;
            ic[2] = a0i - t0i;
            rc[1] = a1r + t1r;
            ic[1] = a1i + t1i;
            rc[3] = a1r - t1r;
            ic[3] = a1i - t1i;
        }
        for stage in 2..REF_LOG2 {
            let half = 1usize << stage;
            let step = half << 1;
            let wr = &tw_re[(half - 1)..(half - 1 + half)];
            let wi = &tw_im[(half - 1)..(half - 1 + half)];
            for (rc, ic) in re.chunks_exact_mut(step).zip(im.chunks_exact_mut(step)) {
                let (are, bre) = rc.split_at_mut(half);
                let (aim, bim) = ic.split_at_mut(half);
                ref_fft_butterfly_block(are, aim, bre, bim, wr, wi);
            }
        }
    }

    struct ReferenceConvolution {
        ir_re: Vec<f32>,
        ir_im: Vec<f32>,
        num_partitions: usize,
        ring_re: Vec<f32>,
        ring_im: Vec<f32>,
        ring_head: usize,
        fft_re: Box<[f32; FFT_SIZE]>,
        fft_im: Box<[f32; FFT_SIZE]>,
    }

    impl ReferenceConvolution {
        fn new(ir_slice: &[f32]) -> Self {
            let num_partitions = ir_slice.len() / FFT_SIZE;
            let mut ir_re = Vec::with_capacity(num_partitions * HALF_BINS);
            let mut ir_im = Vec::with_capacity(num_partitions * HALF_BINS);
            for p in 0..num_partitions {
                let part = &ir_slice[p * FFT_SIZE..(p + 1) * FFT_SIZE];
                for b in 0..HALF_BINS {
                    ir_re.push(part[2 * b]);
                    ir_im.push(part[2 * b + 1]);
                }
            }
            Self {
                ir_re,
                ir_im,
                num_partitions,
                ring_re: vec![0.0; num_partitions * HALF_BINS],
                ring_im: vec![0.0; num_partitions * HALF_BINS],
                ring_head: 0,
                fft_re: Box::new([0.0; FFT_SIZE]),
                fft_im: Box::new([0.0; FFT_SIZE]),
            }
        }

        fn process(&mut self, input: &[f32], output: &mut [f32], gains: [f32; 2]) {
            self.fft_re[..BLOCK_SIZE].copy_from_slice(&input[..BLOCK_SIZE]);
            self.fft_re[BLOCK_SIZE..].fill(0.0);
            self.fft_im.fill(0.0);

            ref_fft(&mut self.fft_re, &mut self.fft_im, false);

            let head = self.ring_head;
            let head_offset = head * HALF_BINS;
            self.ring_re[head_offset..head_offset + HALF_BINS]
                .copy_from_slice(&self.fft_re[..HALF_BINS]);
            self.ring_im[head_offset..head_offset + HALF_BINS]
                .copy_from_slice(&self.fft_im[..HALF_BINS]);

            let split = head_offset + HALF_BINS;
            let (ring_re_first, ring_re_second) = self.ring_re.split_at(split);
            let (ring_im_first, ring_im_second) = self.ring_im.split_at(split);
            let (ir_re_first, ir_re_second) = self.ir_re.split_at(split);
            let (ir_im_first, ir_im_second) = self.ir_im.split_at(split);

            let acc_re = &mut self.fft_re[..HALF_BINS];
            let acc_im = &mut self.fft_im[..HALF_BINS];
            acc_re.fill(0.0);
            acc_im.fill(0.0);
            for (rr, ri, ir, ii) in [
                (ring_re_first, ring_im_first, ir_re_first, ir_im_first),
                (ring_re_second, ring_im_second, ir_re_second, ir_im_second),
            ] {
                for (((xr, xi), ir_p), ii_p) in rr
                    .chunks_exact(HALF_BINS)
                    .rev()
                    .zip(ri.chunks_exact(HALF_BINS).rev())
                    .zip(ir.chunks_exact(HALF_BINS))
                    .zip(ii.chunks_exact(HALF_BINS))
                {
                    for b in 0..HALF_BINS {
                        let (xr, xi, ir_v, ii_v) = (xr[b], xi[b], ir_p[b], ii_p[b]);
                        acc_re[b] += xr * ir_v - xi * ii_v;
                        acc_im[b] += xr * ii_v + xi * ir_v;
                    }
                }
            }

            self.ring_head = ring_next(head, self.num_partitions);

            self.fft_re[HALF_BINS] = 0.0;
            self.fft_im[HALF_BINS] = 0.0;
            for b in 1..HALF_BINS {
                self.fft_re[FFT_SIZE - b] = self.fft_re[b];
                self.fft_im[FFT_SIZE - b] = -self.fft_im[b];
            }

            ref_fft(&mut self.fft_re, &mut self.fft_im, true);

            let gain_start = gains[0];
            let gain_step = (gains[1] - gains[0]) / (BLOCK_SIZE as f32);
            for (i, (dst, &re)) in output[..BLOCK_SIZE]
                .iter_mut()
                .zip(&self.fft_re[BLOCK_SIZE..FFT_SIZE])
                .enumerate()
            {
                let gain = gain_start + gain_step * (i as f32);
                *dst = re * IFFT_SCALE * gain;
            }
        }
    }

    fn next_rand_f32(state: &mut u64) -> f32 {
        *state ^= *state << 13;
        *state ^= *state >> 7;
        *state ^= *state << 17;
        ((*state >> 40) as f32) * (2.0 / 16_777_216.0) - 1.0
    }

    fn make_random_ir(num_partitions: usize, seed: u64) -> Vec<f32> {
        let mut rng = seed;
        let mut ir = vec![0.0f32; num_partitions * FFT_SIZE];
        let scale = 1.0 / (num_partitions as f32).sqrt();
        for x in &mut ir {
            *x = next_rand_f32(&mut rng) * scale;
        }
        // Keep the sentinel slot distinct from IR_SENTINEL.
        if ir[(num_partitions - 1) * FFT_SIZE].to_bits() == IR_SENTINEL {
            ir[(num_partitions - 1) * FFT_SIZE] = 0.0;
        }
        ir
    }

    #[test]
    fn real_fft_matches_reference_across_signals_and_partitions() {
        let gain_schedule = [
            [1.0f32, 1.0],
            [0.25, 0.75],
            [1.0, 0.0],
            [0.0, 1.0],
            [-0.5, 1.25],
        ];
        let mut rng = 0x1234_5678_9ABC_DEF0_u64;

        for &num_partitions in &[1usize, 2, 3, 5, 8, 13, 64, 257] {
            let ir = make_random_ir(num_partitions, 0xA5A5_0000 + num_partitions as u64);
            let desc = test_desc(CONVOLUTION, BLOCK_SIZE as u32, 1, &ir);

            let mut ref_conv = ReferenceConvolution::new(&ir);
            let mut conv = ConvolutionState::from_desc(&desc).expect("scalar convolution state");

            let blocks = if num_partitions <= 13 {
                num_partitions * 3 + 3
            } else {
                num_partitions + 8
            };
            let mut input = vec![0.0f32; BLOCK_SIZE];
            let mut ref_out = vec![0.0f32; BLOCK_SIZE];
            let mut out = vec![0.0f32; BLOCK_SIZE];

            for block in 0..blocks {
                match block {
                    0 => {
                        input.fill(0.0);
                        input[0] = 1.0;
                    }
                    1 => input.fill(1.0), // DC
                    2 => {
                        for (i, s) in input.iter_mut().enumerate() {
                            *s = if i.is_multiple_of(2) { 1.0 } else { -1.0 }; // Nyquist
                        }
                    }
                    3 => {
                        for (i, s) in input.iter_mut().enumerate() {
                            let theta =
                                2.0 * std::f32::consts::PI * 512.0 * (i as f32) / (FFT_SIZE as f32);
                            *s = theta.cos();
                        }
                    }
                    4 => {
                        for (i, s) in input.iter_mut().enumerate() {
                            let theta = 2.0 * std::f32::consts::PI * 1023.0 * (i as f32)
                                / (FFT_SIZE as f32);
                            *s = theta.cos();
                        }
                    }
                    _ => {
                        for s in input.iter_mut() {
                            *s = next_rand_f32(&mut rng);
                        }
                    }
                }

                let gains = gain_schedule[block % gain_schedule.len()];
                ref_conv.process(&input, &mut ref_out, gains);
                conv.process(&input, &mut out, gains);

                let max_err = ref_out
                    .iter()
                    .zip(out.iter())
                    .map(|(a, b)| (a - b).abs())
                    .fold(0.0f32, f32::max);
                let peak = ref_out.iter().fold(0.0f32, |m, v| m.max(v.abs())).max(1e-6);
                assert!(
                    max_err / peak < 1e-4,
                    "{num_partitions} partitions: {max_err} against {peak} (block {block})"
                );
            }
        }
    }

    #[test]
    fn multi_partition_wrap_matches_reference() {
        let mut re = [0.0f32; FFT_SIZE];
        let mut im = [0.0f32; FFT_SIZE];
        let orig_re: [f32; FFT_SIZE] = std::array::from_fn(|i| ((i * 17) as f32 * 0.031).sin());
        let orig_im: [f32; FFT_SIZE] =
            std::array::from_fn(|i| ((i * 11) as f32 * 0.019).cos() * 0.5);
        re.copy_from_slice(&orig_re);
        im.copy_from_slice(&orig_im);
        ref_fft(&mut re, &mut im, false);
        ref_fft(&mut re, &mut im, true);
        let inv_n = 1.0 / (FFT_SIZE as f32);
        for i in 0..FFT_SIZE {
            let err_re = (re[i] * inv_n - orig_re[i]).abs();
            let err_im = (im[i] * inv_n - orig_im[i]).abs();
            assert!(
                err_re < 1e-4 && err_im < 1e-4,
                "ref_fft roundtrip mismatch at {i}: {err_re}, {err_im}"
            );
        }

        // 3 partitions: process 5 blocks so ring_head wraps completely twice.
        let partitions = 3usize;
        let ir: Vec<f32> = (0..partitions * FFT_SIZE)
            .map(|i| ((i % 97) as f32 - 48.0) * 0.002)
            .collect();
        let desc = test_desc(CONVOLUTION, BLOCK_SIZE as u32, 1, &ir);
        let mut conv = ConvolutionState::from_desc(&desc).expect("3-partition convolution");

        let mut ref_ring_re = vec![0.0f32; partitions * HALF_BINS];
        let mut ref_ring_im = vec![0.0f32; partitions * HALF_BINS];
        for step in 0..5usize {
            let input: Vec<f32> = (0..BLOCK_SIZE)
                .map(|i| (((step * BLOCK_SIZE + i) as f32) * 0.07).sin() * 0.5)
                .collect();
            let mut got = vec![0.0f32; BLOCK_SIZE];
            conv.process(&input, &mut got, [0.5, 1.0]);

            let mut x_re = [0.0f32; FFT_SIZE];
            let mut x_im = [0.0f32; FFT_SIZE];
            x_re[..BLOCK_SIZE].copy_from_slice(&input);
            ref_fft(&mut x_re, &mut x_im, false);
            let head = step % partitions;
            ref_ring_re[head * HALF_BINS..(head + 1) * HALF_BINS]
                .copy_from_slice(&x_re[..HALF_BINS]);
            ref_ring_im[head * HALF_BINS..(head + 1) * HALF_BINS]
                .copy_from_slice(&x_im[..HALF_BINS]);

            x_re.fill(0.0);
            x_im.fill(0.0);
            for k in 0..partitions {
                let slot = ring_slot(head, partitions, k);
                for b in 0..HALF_BINS {
                    let xr = ref_ring_re[slot * HALF_BINS + b];
                    let xi = ref_ring_im[slot * HALF_BINS + b];
                    let ir_re = ir[k * FFT_SIZE + 2 * b];
                    let ir_im = ir[k * FFT_SIZE + 2 * b + 1];
                    x_re[b] += xr * ir_re - xi * ir_im;
                    x_im[b] += xr * ir_im + xi * ir_re;
                }
            }
            for b in 1..HALF_BINS {
                x_re[FFT_SIZE - b] = x_re[b];
                x_im[FFT_SIZE - b] = -x_im[b];
            }
            ref_fft(&mut x_re, &mut x_im, true);
            for (i, &sample) in got.iter().enumerate() {
                let gain = 0.5 + 0.5 * (i as f32 / BLOCK_SIZE as f32);
                let expected = x_re[BLOCK_SIZE + i] * IFFT_SCALE * gain;
                assert!(
                    (sample - expected).abs() < 1e-4,
                    "step {step} sample {i}: got {sample}, expected {expected}"
                );
            }
        }
    }

    #[test]
    fn transient_nan_input_clears_after_num_partitions_blocks() {
        let mut rng = 0x55AA_1234_8765_4321_u64;
        for &num_partitions in &[1usize, 2, 7] {
            let ir = make_random_ir(num_partitions, 0x7777_0000 + num_partitions as u64);
            let desc = test_desc(CONVOLUTION, BLOCK_SIZE as u32, 1, &ir);
            let mut ref_conv = ReferenceConvolution::new(&ir);
            let mut conv = ConvolutionState::from_desc(&desc).expect("scalar convolution state");

            let mut clean = [0.0f32; BLOCK_SIZE];
            for s in &mut clean {
                *s = next_rand_f32(&mut rng);
            }
            let zeros = [0.0f32; BLOCK_SIZE];
            let mut ref_out = [0.0f32; BLOCK_SIZE];
            let mut out = [0.0f32; BLOCK_SIZE];

            ref_conv.process(&clean, &mut ref_out, [1.0, 1.0]);
            conv.process(&clean, &mut out, [1.0, 1.0]);

            let mut nan_block = clean;
            nan_block[0] = f32::NAN;
            nan_block[511] = f32::NAN;
            nan_block[1023] = f32::NAN;
            ref_conv.process(&zeros, &mut ref_out, [0.5, 0.75]);
            conv.process(&nan_block, &mut out, [0.5, 0.75]);

            for _ in 0..num_partitions {
                for s in &mut clean {
                    *s = next_rand_f32(&mut rng);
                }
                ref_conv.process(&clean, &mut ref_out, [0.25, 0.9]);
                conv.process(&clean, &mut out, [0.25, 0.9]);
            }

            for spec in &conv.ring {
                assert!(spec.re.iter().all(|x| x.is_finite()));
                assert!(spec.im.iter().all(|x| x.is_finite()));
            }
            assert!(out.iter().all(|x| x.is_finite()));
            let max_err = ref_out
                .iter()
                .zip(out.iter())
                .map(|(a, b)| (a - b).abs())
                .fold(0.0f32, f32::max);
            let peak = ref_out.iter().fold(0.0f32, |m, v| m.max(v.abs())).max(1e-6);
            assert!(
                max_err / peak < 1e-4,
                "NaN recovery mismatch (partitions={num_partitions}): {max_err} against {peak}"
            );
        }
    }

    fn median5(mut vals: [f64; 5]) -> f64 {
        vals.sort_by(f64::total_cmp);
        vals[2]
    }

    #[test]
    #[ignore = "microbenchmark: run in --release with -- --ignored --nocapture"]
    fn bench_convolution_us_per_block() {
        const ROUNDS: usize = 5;

        let mut rng = 0xCAFE_BABE_1234_5678_u64;
        let mut input = [0.0f32; BLOCK_SIZE];
        for s in &mut input {
            *s = next_rand_f32(&mut rng);
        }
        let mut output = [0.0f32; BLOCK_SIZE];
        let gains = [0.5f32, 0.95];

        for &num_partitions in &[1usize, 8, 32, 64] {
            let ir = make_random_ir(num_partitions, 0xBEEF_0000 + num_partitions as u64);
            let desc = test_desc(CONVOLUTION, BLOCK_SIZE as u32, 1, &ir);
            let mut ref_conv = ReferenceConvolution::new(&ir);
            let mut scalar_conv = ConvolutionState::from_desc(&desc).unwrap();

            let iters = match num_partitions {
                1 => 20_000,
                8 => 10_000,
                _ => 4_000,
            };

            for _ in 0..200 {
                ref_conv.process(&input, &mut output, gains);
                scalar_conv.process(&input, &mut output, gains);
            }

            let mut ref_rounds = [0.0f64; ROUNDS];
            let mut scalar_rounds = [0.0f64; ROUNDS];

            for round in 0..ROUNDS {
                let t0 = std::time::Instant::now();
                for _ in 0..iters {
                    ref_conv.process(std::hint::black_box(&input), &mut output, gains);
                    std::hint::black_box(output[0]);
                }
                let ref_us = t0.elapsed().as_secs_f64() * 1e6 / (iters as f64);

                let t1 = std::time::Instant::now();
                for _ in 0..iters {
                    scalar_conv.process(std::hint::black_box(&input), &mut output, gains);
                    std::hint::black_box(output[0]);
                }
                let scalar_us = t1.elapsed().as_secs_f64() * 1e6 / (iters as f64);

                ref_rounds[round] = ref_us;
                scalar_rounds[round] = scalar_us;
                eprintln!(
                    "partitions={num_partitions:2} round {}/{ROUNDS}: main_ref={ref_us:6.2} us/blk, scalar_r2c={scalar_us:6.2} us/blk ({:.2}x)",
                    round + 1,
                    ref_us / scalar_us
                );
            }

            let ref_med = median5(ref_rounds);
            let scalar_med = median5(scalar_rounds);
            eprintln!(
                "partitions={num_partitions:2} median ({ROUNDS} alternating rounds): main_ref={ref_med:6.2} us/blk, scalar_r2c={scalar_med:6.2} us/blk (speedup={:.2}x)",
                ref_med / scalar_med
            );
        }
    }
}
