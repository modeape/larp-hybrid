//! The title's level-of-detail and culling settings, overridden at load
//! (`LARP_LOD_SCALE`, `LARP_SMALL_CULL`, `LARP_VEHICLE_LOD_BIAS`;
//! each off without it): fewer and cheaper draws for CPU recording and GPU shading.
//!
//! Ported from ReVIctory / Darner-Hybrid for `game_scarlett_master.exe` 1.0.2.1.
//! Patches the sites in `CSettingsManager::ApplySettings` (+0x22434a0) that
//! copy `lodScale`, `smallCullThreshold`, and `vehicleLodBias` into the
//! engine globals, verifying every expected byte before writing.

/// A patch site inside the mapped title image.
pub(crate) struct Site {
    pub at: usize,
    pub what: &'static str,
    pub bytes: &'static [u8],
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Patched {
    Done,
    Differs,
    Failed(&'static str),
}

pub(crate) const LOD_SCALE_GLOBAL: usize = 0xa15e200;
pub(crate) const LOD_METRES_GLOBAL: usize = 0x6b520b0;
pub(crate) const SMALL_CULL_GLOBAL: usize = 0x684984c;
pub(crate) const VEHICLE_LOD_BIAS_GLOBAL: usize = 0x8fe0850;
#[cfg(test)]
pub(crate) const VEHICLE_LOD_BIAS_SETTER: usize = 0x5eef340;

/// +0x224360a: `vmovss xmm0, [rsi+0xd4]` (`lodScale`) ; `vmovss [+0xa15e200], xmm0`.
pub(crate) const LOD_SCALE: Site = Site {
    at: 0x224360a,
    what: "world LOD scale",
    bytes: &[
        0xc5, 0xfa, 0x10, 0x86, 0xd4, 0x00, 0x00, 0x00,
        0xc5, 0xfa, 0x11, 0x05, 0xe6, 0xab, 0xf1, 0x07,
    ],
};

/// +0x2243651: `vmovss xmm0, [rsi+0x10c]` (`smallCullThreshold`) ; `vmovss [+0x684984c], xmm0`.
pub(crate) const SMALL_CULL: Site = Site {
    at: 0x2243651,
    what: "small-object cull threshold",
    bytes: &[
        0xc5, 0xfa, 0x10, 0x86, 0x0c, 0x01, 0x00, 0x00,
        0xc5, 0xfa, 0x11, 0x05, 0xeb, 0x61, 0x60, 0x04,
    ],
};

/// +0x2243720: `vmovss xmm0, [rsi+0x184]` (`vehicleLodBias`) ; `call +0x5eef340`.
pub(crate) const VEHICLE_LOD_BIAS: Site = Site {
    at: 0x2243720,
    what: "vehicle LOD bias",
    bytes: &[
        0xc5, 0xfa, 0x10, 0x86, 0x84, 0x01, 0x00, 0x00,
        0xe8, 0x13, 0xbc, 0xca, 0x03,
    ],
};

fn rel(to: usize, next: usize) -> [u8; 4] {
    ((to as i64 - next as i64) as i32).to_le_bytes()
}

pub(crate) fn lod_scale_code(scale: f32) -> Vec<u8> {
    let mut c = vec![0xb8];
    c.extend(scale.to_bits().to_le_bytes());
    c.extend([0x89, 0x05]);
    c.extend(rel(LOD_SCALE_GLOBAL, LOD_SCALE.at + c.len() + 4));
    c.extend([0xc5, 0xf9, 0x6e, 0xc0, 0x90]);
    c
}

fn store_code(at: usize, global: usize, value: f32, len: usize) -> Vec<u8> {
    let mut c = vec![0xc7, 0x05];
    c.extend(rel(global, at + c.len() + 8));
    c.extend(value.to_bits().to_le_bytes());
    c.resize(len, 0x90);
    c
}

pub(crate) fn small_cull_code(threshold: f32) -> Vec<u8> {
    store_code(SMALL_CULL.at, SMALL_CULL_GLOBAL, threshold, SMALL_CULL.bytes.len())
}

pub(crate) fn vehicle_lod_bias_code(bias: f32) -> Vec<u8> {
    store_code(VEHICLE_LOD_BIAS.at, VEHICLE_LOD_BIAS_GLOBAL, bias, VEHICLE_LOD_BIAS.bytes.len())
}

fn asked(var: &str, range: std::ops::RangeInclusive<f32>) -> Option<f32> {
    let spec = std::env::var(var).ok()?;
    let value = parse(&spec, range.clone());
    if value.is_none() && !is_off(&spec) {
        eprintln!(
            "larp: {var}={spec}: expected {} to {}, or 0/off for the title's own",
            range.start(),
            range.end()
        );
    }
    value
}

fn is_off(spec: &str) -> bool {
    let s = spec.trim();
    s.is_empty() || s == "0" || s.eq_ignore_ascii_case("off")
}

pub(crate) fn parse(spec: &str, range: std::ops::RangeInclusive<f32>) -> Option<f32> {
    if is_off(spec) {
        return None;
    }
    spec.trim()
        .parse::<f32>()
        .ok()
        .filter(|v| v.is_finite() && *v != 0.0 && range.contains(v))
}

pub(crate) fn asked_lod_scale() -> Option<f32> {
    asked("LARP_LOD_SCALE", 0.05..=1.0)
}

pub(crate) fn asked_small_cull() -> Option<f32> {
    asked("LARP_SMALL_CULL", 0.25..=16.0)
}

pub(crate) fn asked_vehicle_lod_bias() -> Option<f32> {
    asked("LARP_VEHICLE_LOD_BIAS", -2.0..=4.0)
}

#[cfg(windows)]
unsafe fn write_site(base: usize, size: usize, site: &Site, code: &[u8]) -> Patched {
    if code.len() != site.bytes.len() {
        return Patched::Failed("replacement length mismatch");
    }
    if site.at.checked_add(site.bytes.len()).is_none_or(|end| end > size) {
        return Patched::Failed("outside the image");
    }
    // SAFETY: verified bounds inside mapped image, no title thread running yet.
    match unsafe { crate::detour::patch(base + site.at, site.bytes, code) } {
        Ok(()) => Patched::Done,
        Err(crate::detour::DetourError::OtherCode(_)) => Patched::Differs,
        Err(_) => Patched::Failed("patch failed"),
    }
}

#[cfg(windows)]
fn hold(base: usize, held: Vec<(usize, f32)>) {
    let spawned = std::thread::Builder::new().name("larp-lod".into()).spawn(move || {
        let mut said = 0;
        loop {
            std::thread::sleep(std::time::Duration::from_millis(500));
            for &(offset, value) in &held {
                let at = (base + offset) as *mut u32;
                // SAFETY: aligned global in mapped title image.
                let was = f32::from_bits(unsafe { at.read_volatile() });
                if was == value {
                    continue;
                }
                // SAFETY: as above.
                unsafe { at.write_volatile(value.to_bits()) };
                if said < 16 {
                    said += 1;
                    tracing::info!(
                        global = format_args!("{offset:#x}"),
                        was,
                        now = value,
                        "detail: put back to what was asked"
                    );
                }
            }
        }
    });
    if let Err(e) = spawned {
        tracing::warn!(error = %e, "detail: no thread to keep the values asked for");
    }
}

#[cfg(windows)]
type Asked = (&'static Site, Vec<u8>, String, Vec<(usize, f32)>);

/// Applies `LARP_LOD_SCALE`, `LARP_SMALL_CULL`, and `LARP_VEHICLE_LOD_BIAS`.
/// Pass `spawn_holder = false` during dry-runs (`!execute`) so no background
/// thread is spawned.
///
/// # Safety
/// The image of `size` bytes at `base` stays mapped and no thread runs its
/// code yet.
#[cfg(windows)]
pub unsafe fn apply_asked(base: usize, size: usize, spawn_holder: bool) {
    let mut asked: Vec<Asked> = Vec::new();
    if let Some(s) = asked_lod_scale() {
        let metres = s.clamp(0.0, 1.0) * 950.0 + 50.0;
        asked.push((
            &LOD_SCALE,
            lod_scale_code(s),
            format!("{s} ({metres:.0} m)"),
            vec![(LOD_SCALE_GLOBAL, s), (LOD_METRES_GLOBAL, metres)],
        ));
    }
    if let Some(t) = asked_small_cull() {
        asked.push((&SMALL_CULL, small_cull_code(t), format!("{t}"), vec![(SMALL_CULL_GLOBAL, t)]));
    }
    if let Some(b) = asked_vehicle_lod_bias() {
        asked.push((
            &VEHICLE_LOD_BIAS,
            vehicle_lod_bias_code(b),
            format!("{b}"),
            vec![(VEHICLE_LOD_BIAS_GLOBAL, b)],
        ));
    }
    let mut held = Vec::new();
    for (site, code, value, globals) in asked {
        // SAFETY: delegated to caller.
        let done = unsafe { write_site(base, size, site, &code) };
        let offset = format!("{:#x}", site.at);
        match done {
            Patched::Done => tracing::info!(site = %offset, what = site.what, value, "detail: patched"),
            Patched::Differs => tracing::warn!(site = %offset, what = site.what, "detail: not patched (bytes differ)"),
            Patched::Failed(why) => tracing::warn!(site = %offset, what = site.what, why, "detail: not patched"),
        }
        println!("detail         {} ({value}) at title+{offset}: {done:?}", site.what);
        if done == Patched::Done {
            held.extend(globals);
        }
    }
    if spawn_holder && !held.is_empty() {
        hold(base, held);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn target(at: usize, code: &[u8], end: usize) -> usize {
        (at as i64 + end as i64 + i64::from(i32::from_le_bytes(code[end - 4..end].try_into().unwrap()))) as usize
    }

    #[test]
    fn sites_and_codes_match() {
        assert_eq!(target(LOD_SCALE.at, LOD_SCALE.bytes, 16), LOD_SCALE_GLOBAL);
        assert_eq!(target(SMALL_CULL.at, SMALL_CULL.bytes, 16), SMALL_CULL_GLOBAL);
        assert_eq!(target(VEHICLE_LOD_BIAS.at, VEHICLE_LOD_BIAS.bytes, 13), VEHICLE_LOD_BIAS_SETTER);

        let lod = lod_scale_code(0.85);
        assert_eq!(lod.len(), LOD_SCALE.bytes.len());
        assert_eq!(target(LOD_SCALE.at, &lod, 11), LOD_SCALE_GLOBAL);

        let cull = small_cull_code(1.35);
        assert_eq!(cull.len(), SMALL_CULL.bytes.len());
        assert_eq!(f32::from_bits(u32::from_le_bytes(cull[6..10].try_into().unwrap())), 1.35);
    }

    #[test]
    fn switches_parse() {
        assert_eq!(parse("0.85", 0.05..=1.0), Some(0.85));
        assert_eq!(parse("off", 0.05..=1.0), None);
        assert_eq!(parse("1.35", 0.25..=16.0), Some(1.35));
    }
}
