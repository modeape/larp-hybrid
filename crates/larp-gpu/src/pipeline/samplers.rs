//! Static samplers given to the host's driver in one order in every run.
//!
//! The driver gives each distinct static sampler a place in a table of the
//! device's when a root signature with it is made, first come first served,
//! and a compiled pipeline holds its samplers' places. So does its cached
//! blob (`super::blobs`), and the driver takes the blob in a later run
//! whatever the places are then: the pipeline samples through other samplers,
//! with no error. The pipeline workers' order differs from run to run, so a
//! first start was right and the next ones showed blocky shadows and dark
//! skin (gamingwithhomie/larp #1554, #1607; Linux: #1007).
//!
//! Measured on an RTX 5080, driver 617.42: a compute pipeline loaded from its
//! blob read 0.800 for 0.500 with one to thirty other samplers made before
//! its own, and 0.500 with its samplers made first in a fixed order.
//!
//! Under Wine, vkd3d-proton's descriptor-heap path (its default on NVIDIA)
//! only describes a root signature's static samplers to the driver, which
//! gives a sampler its place when the first pipeline that samples through it
//! is compiled, so root signatures do not fix the places there. A blob or a
//! driver cache entry made with other places is compiled again. The order is
//! kept there on every GPU.
//!
//! So the samplers are made right after the device, before anything else has
//! one, in one order, and kept ([`prime`]): the title's ([`TITLE`]), then
//! under Wine those met outside it in earlier runs, in the order of a list
//! kept beside the blobs ([`list`]). On native Windows (NVIDIA only) each is
//! made in a root signature, under Wine in a compute pipeline of its own. A
//! sampler's place is its index in that order, and the places are part of a
//! blob's name ([`places`]): blobs written in another order are not read. A
//! sampler met later gets a place of this run's own, and so do the names of
//! its pipelines; under Wine it is added to the list and has its place from
//! the next start on. When the driver refuses one of the order, the order
//! ends before that one this start: the ones before it keep their places,
//! it and the ones after it get places of this run's own, and nothing is
//! added to the list. Under Wine a refused title sampler turns the order off
//! for the start instead ([`Refused`]).
//!
//! On native Windows a [`GENERATION`] is part of the names too ([`tag`]):
//! blobs with static samplers written there before it (larp 1.2.2 to
//! 1.2.6-rc.1, whose names had none) are not read, and their pipelines are
//! compiled again, once, in the same order and places. Only larp's own blob
//! names change: the serialized root signatures stay byte for byte the same,
//! so the driver's own shader cache still serves what it holds. Pipelines
//! without static samplers and other GPUs on native Windows are as before,
//! and the names under Wine take no generation: their places are new with
//! the order there, so there is nothing to pass over.
//!
//! The layer's own static samplers (`crate::sharpen`, `crate::mvfg`,
//! `crate::planes`) are made after [`prime`] and never named by place: they
//! come after the ordered ones and move none of them.
//!
//! The same idea as Darner's static sampler order (TrustNo1/Darner,
//! GPL-3.0-or-later) and its Wine version in larpcity/larp #1008.

use std::sync::{Mutex, OnceLock};
use std::time::Instant;

use larp_shader::emit::StaticSampler;
use windows::Win32::Graphics::Direct3D::ID3DBlob;
use windows::Win32::Graphics::Direct3D12::*;
use windows::Win32::Graphics::Dxgi::{CreateDXGIFactory2, DXGI_CREATE_FACTORY_FLAGS, IDXGIAdapter1, IDXGIFactory4};

mod list;

/// Filter, the three address modes, LOD bias (bits), anisotropy, comparison,
/// border, least and greatest LOD (bits).
type Words = [u32; 10];

/// Every static sampler of the title's shaders and of `shaders/replace`.
/// Append only, NEVER reorder, change or remove an entry: its index is its
/// place, which blobs on players' disks are named by (see `RELEASED` in the
/// tests for what a moved place does).
const TITLE: [Words; 27] = [
    [0x15, 0x3, 0x3, 0x3, 0x0, 0x1, 0x1, 0x0, 0x0, 0x41400000],
    [0x15, 0x1, 0x1, 0x1, 0x0, 0x1, 0x1, 0x0, 0x0, 0x41400000],
    [0x0, 0x3, 0x3, 0x3, 0x0, 0x1, 0x1, 0x0, 0x0, 0x41400000],
    [0x14, 0x3, 0x3, 0x3, 0x0, 0x1, 0x1, 0x0, 0x0, 0x41400000],
    [0x95, 0x4, 0x4, 0x3, 0x0, 0x1, 0x4, 0x2, 0x0, 0x41400000],
    [0x15, 0x4, 0x4, 0x3, 0x0, 0x1, 0x1, 0x2, 0x0, 0x41400000],
    [0x15, 0x4, 0x4, 0x4, 0x0, 0x1, 0x1, 0x0, 0x0, 0x41400000],
    [0x0, 0x1, 0x1, 0x1, 0x0, 0x1, 0x1, 0x0, 0x0, 0x41400000],
    [0x95, 0x3, 0x3, 0x3, 0x0, 0x1, 0x4, 0x0, 0x0, 0x41400000],
    [0x14, 0x1, 0x1, 0x1, 0x0, 0x1, 0x1, 0x0, 0x0, 0x41400000],
    [0x55, 0x1, 0x1, 0x1, 0x0, 0x4, 0x1, 0x0, 0x0, 0x41400000],
    [0x0, 0x4, 0x4, 0x4, 0x0, 0x1, 0x1, 0x0, 0x0, 0x41400000],
    [0x15, 0x3, 0x1, 0x1, 0x0, 0x1, 0x1, 0x0, 0x0, 0x41400000],
    [0x14, 0x1, 0x1, 0x4, 0x0, 0x1, 0x1, 0x0, 0x0, 0x41400000],
    [0x55, 0x4, 0x4, 0x4, 0x0, 0x4, 0x1, 0x0, 0x0, 0x41400000],
    [0x14, 0x4, 0x4, 0x4, 0x0, 0x1, 0x1, 0x0, 0x0, 0x41400000],
    [0x55, 0x3, 0x3, 0x3, 0x0, 0x4, 0x1, 0x0, 0x0, 0x41400000],
    [0x55, 0x3, 0x3, 0x3, 0x0, 0x8, 0x1, 0x0, 0x0, 0x41400000],
    [0x55, 0x1, 0x1, 0x1, 0xbfc00000, 0x2, 0x1, 0x0, 0x0, 0x41400000],
    [0x15, 0x4, 0x4, 0x4, 0x0, 0x1, 0x1, 0x2, 0x0, 0x41400000],
    [0x15, 0x1, 0x1, 0x1, 0xbf000000, 0x1, 0x1, 0x0, 0x0, 0x41400000],
    [0x15, 0x3, 0x4, 0x1, 0x0, 0x1, 0x1, 0x0, 0x0, 0x41400000],
    [0x15, 0x4, 0x4, 0x1, 0x0, 0x1, 0x1, 0x0, 0x0, 0x41400000],
    [0x0, 0x4, 0x4, 0x1, 0x0, 0x1, 0x1, 0x0, 0x0, 0x41400000],
    [0x15, 0x3, 0x3, 0x1, 0x0, 0x1, 0x1, 0x0, 0x0, 0x41400000],
    [0x15, 0x2, 0x2, 0x2, 0x0, 0x1, 0x1, 0x0, 0x0, 0x41400000],
    [0x0, 0x3, 0x3, 0x1, 0x0, 0x1, 0x1, 0x0, 0x0, 0x41400000],
];

/// How the driver is given a sampler for it to take its place.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Method {
    /// In a root signature (native Windows).
    RootSignature,
    /// In a compute pipeline that samples through it (Wine).
    Pipeline,
}

/// This run's order, set by [`prime`] where the order matters (NVIDIA on
/// native Windows, every GPU under Wine).
struct Order {
    /// How the samplers are given to the driver.
    method: Method,
    /// The samplers in the places every run gives them ([`every_run`]).
    every_run: Vec<Words>,
    /// The order as read at the start, the title's samplers and refused
    /// ones included: a sampler in it is never listed again.
    read: Vec<Words>,
    /// What [`identity`] says.
    identity: Vec<u8>,
    /// Whether newly met samplers are added to the list ([`Kept`]).
    listing: bool,
    made: Mutex<Made>,
}

/// The samplers made, by place, and what they were made in: kept, so that
/// the driver keeps the places.
struct Made {
    samplers: Vec<Words>,
    _roots: Vec<ID3D12RootSignature>,
    _pipelines: Vec<ID3D12PipelineState>,
}

// SAFETY: D3D12 objects are free-threaded; these are only held.
unsafe impl Send for Made {}

static ORDER: OnceLock<Order> = OnceLock::new();

/// Makes the samplers in their order. Called right after the device is
/// made, before anything else has a static sampler.
pub(crate) fn prime(device: &ID3D12Device) {
    let Some(method) = method(crate::host::on_wine(), || nvidia(device)) else {
        return;
    };
    let every_run = every_run(&match method {
        Method::RootSignature => Vec::new(),
        Method::Pipeline => list::read(),
    });
    let began = Instant::now();
    let mut made = Made {
        samplers: Vec::new(),
        _roots: Vec::new(),
        _pipelines: Vec::new(),
    };
    let keep = match place(method, &every_run, |w| made.make(device, w, method)) {
        Ok(keep) => {
            tracing::info!(
                samplers = every_run.len(),
                ?method,
                ms = began.elapsed().as_millis() as u64,
                "static samplers: made first, in a fixed order"
            );
            Some(keep)
        }
        Err(refusal) => {
            let Refusal { at, why, error } = &refusal;
            match method {
                Method::RootSignature => tracing::warn!(
                    error = %error,
                    sampler = ?every_run[*at],
                    placed = at,
                    "static samplers: one was refused, the order ends before it this run; \
                     pipelines with it or a later one are compiled at every start"
                ),
                Method::Pipeline => tracing::warn!(
                    error = %error,
                    sampler = ?every_run[*at],
                    "static samplers: {}",
                    why.said()
                ),
            }
            refusal.kept(&every_run)
        }
    };
    if let Some(keep) = keep {
        let _ = ORDER.set(order(method, keep, every_run, made));
    }
}

impl Order {
    /// [`name_places`] for `stages` by this run's order, with `made` the
    /// samplers made, by place.
    fn name(&self, made: &mut Vec<Words>, stages: &[Vec<Words>], run: u128) -> Named {
        name_places(&tag(self.method), &self.every_run, made, stages, run)
    }
}

/// A sampler of the order the driver refused in [`prime`].
struct Refusal<E> {
    /// Its index in the order.
    at: usize,
    /// What is kept of the order for it.
    why: Refused,
    /// What the driver said.
    error: E,
}

impl<E> Refusal<E> {
    /// What [`prime`] keeps of the order `every_run` it was refused in:
    /// `None` for no order.
    fn kept(&self, every_run: &[Words]) -> Option<Kept> {
        kept(self.why, every_run, self.at)
    }
}

/// Gives the driver `every_run` in order by `method` through `make` until
/// it refuses one: the whole order, or the refusal. A refused sampler may
/// have taken a place, so the ones after it are not made then.
fn place<E>(
    method: Method,
    every_run: &[Words],
    mut make: impl FnMut(&Words) -> Result<(), E>,
) -> Result<Kept, Refusal<E>> {
    for (at, w) in every_run.iter().enumerate() {
        if let Err(error) = make(w) {
            return Err(Refusal {
                at,
                why: refused(method, at),
                error,
            });
        }
    }
    Ok(whole(method, every_run))
}

/// This run's [`Order`]: `keep` of the order `read`, with `made` the
/// objects the driver was given its samplers in.
fn order(method: Method, keep: Kept, read: Vec<Words>, mut made: Made) -> Order {
    made.samplers.clone_from(&keep.every_run);
    Order {
        method,
        identity: identity_of(&keep.every_run),
        every_run: keep.every_run,
        read,
        listing: keep.listing,
        made: Mutex::new(made),
    }
}

/// What [`prime`] keeps of the order when the driver refused one of it.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Refused {
    /// No order: blobs are named without places. Under Wine, places taken
    /// in another order only cost compiles, never wrong sampling, and with
    /// a title sampler refused at every start the pipelines with it or a
    /// later one would otherwise be named for that start alone.
    Unordered,
    /// The order up to the refused one: those places stay every run's, and
    /// a sampler refused at every start costs only its own and later ones'
    /// places. On native Windows a blob is read whatever its places, so
    /// this is the only order kept there.
    Prefix,
}

impl Refused {
    /// The log line's words for it under Wine.
    fn said(self) -> &'static str {
        match self {
            Refused::Unordered => "one of the title's was refused, the order is not kept this run",
            Refused::Prefix => "a listed one was refused, the order ends before it this run",
        }
    }
}

/// What [`prime`] keeps when `method` was refused the order's sampler at
/// `at`. Root signatures are the method on native Windows, pipelines under
/// Wine ([`method`]), and the choice follows the platform.
fn refused(method: Method, at: usize) -> Refused {
    match method {
        Method::RootSignature => Refused::Prefix,
        Method::Pipeline if at < TITLE.len() => Refused::Unordered,
        Method::Pipeline => Refused::Prefix,
    }
}

/// The order [`prime`] keeps: [`whole`]'s or [`kept`]'s.
#[derive(Debug, PartialEq, Eq)]
struct Kept {
    /// The samplers in the places every run gives them.
    every_run: Vec<Words>,
    /// Whether newly met samplers are added to the list: under Wine with
    /// the order whole. After a refusal a sampler added would sit past the
    /// refused one and never get a place.
    listing: bool,
}

/// What [`prime`] keeps when the driver took `every_run` whole.
fn whole(method: Method, every_run: &[Words]) -> Kept {
    Kept {
        every_run: every_run.to_vec(),
        listing: method == Method::Pipeline,
    }
}

/// What is kept of `every_run` when its sampler at `at` was refused, `why`:
/// `None` for no order. The order before it was made before anything else,
/// so those places are every run's.
fn kept(why: Refused, every_run: &[Words], at: usize) -> Option<Kept> {
    match why {
        Refused::Unordered => None,
        Refused::Prefix => Some(Kept {
            every_run: every_run[..at].to_vec(),
            listing: false,
        }),
    }
}

/// How the samplers are given to the driver: in pipelines under Wine on
/// every GPU, in root signatures on native Windows with NVIDIA's driver;
/// `None` where the order is not kept.
fn method(wine: bool, nvidia: impl FnOnce() -> bool) -> Option<Method> {
    if wine {
        Some(Method::Pipeline)
    } else {
        nvidia().then_some(Method::RootSignature)
    }
}

/// The order every run starts with: [`TITLE`], then those of `listed` not in
/// it, each once, in their order.
fn every_run(listed: &[Words]) -> Vec<Words> {
    let mut order = TITLE.to_vec();
    for w in listed {
        if !order.contains(w) {
            order.push(*w);
        }
    }
    order
}

/// What a blob's name takes for a pipeline's static samplers besides its
/// root signature ([`places`]). `super::blobs::name` asks for it, so no
/// name of a pipeline is made without it.
pub(crate) struct Places(Vec<u8>);

impl Places {
    /// The bytes for the blob's name.
    pub(crate) fn bytes(&self) -> &[u8] {
        &self.0
    }

    /// The places of a pipeline without static samplers.
    #[cfg(test)]
    pub(crate) fn none() -> Self {
        Self(Vec::new())
    }

    /// Places of the given bytes, for a test's names.
    #[cfg(test)]
    pub(crate) fn of(bytes: Vec<u8>) -> Self {
        Self(bytes)
    }
}

/// The places of the samplers of a pipeline's stages (`stages`, each stage's
/// in its root signature's order). Empty where the order does not matter.
/// For a sampler not in this run's order the place is this run's own, and
/// so is the name: a later run never reads the blob. Call before the root
/// signature is made.
pub(crate) fn places(device: &ID3D12Device, stages: &[&[StaticSampler]]) -> Places {
    let Some(order) = ORDER.get().filter(|_| stages.iter().any(|s| !s.is_empty())) else {
        return Places(Vec::new());
    };
    let stages: Vec<Vec<Words>> = stages
        .iter()
        .map(|s| s.iter().map(words).collect())
        .collect();
    // Held while the met ones are made and listed: a sampler's index in
    // `made` is the place the driver gives it, and the list has one writer
    // in this process.
    let mut made = order.made.lock().unwrap_or_else(|e| e.into_inner());
    let named = order.name(&mut made.samplers, &stages, run());
    let mut accepted = Vec::new();
    for w in &named.met {
        match made.make(device, w, order.method) {
            Ok(()) => accepted.push(*w),
            Err(e) => tracing::warn!(error = %e, sampler = ?w, "static samplers: refused"),
        }
    }
    let unlisted = if order.listing {
        unlisted(&accepted, &order.read)
    } else {
        Vec::new()
    };
    for w in &named.met {
        if unlisted.contains(w) {
            tracing::warn!(
                sampler = ?w,
                "static samplers: one not in the list, added to it; its pipelines keep their \
                 names from the next start on"
            );
        } else {
            tracing::warn!(
                sampler = ?w,
                "static samplers: one not in the order, its pipelines are compiled at every start"
            );
        }
    }
    if !unlisted.is_empty() {
        list::append(&unlisted);
    }
    if named.run_own {
        RUN_OWN.set(true);
    }
    Places(named.bytes)
}

/// Of the samplers the driver `accepted`, those not `read` from the list or
/// the title at the start: a refused one is never listed, so that a later
/// start does not stop its order at it.
fn unlisted(accepted: &[Words], read: &[Words]) -> Vec<Words> {
    accepted
        .iter()
        .filter(|w| !read.contains(w))
        .copied()
        .collect()
}

/// Part of the name of every blob with static samplers on native Windows
/// NVIDIA ([`tag`]). Bumped when a release must pass over the blobs with static
/// samplers written before it there, without touching the serialized root
/// signatures or the driver's own shader cache. The old blobs stay on disk
/// under names no longer asked for.
const GENERATION: u32 = 1;

/// The tag before each stage's places ([`name_places`]). On native Windows
/// it holds the [`GENERATION`], so blobs written before it are passed over
/// once; under Wine the places are new with the order, so there is nothing
/// to pass over.
fn tag(method: Method) -> Vec<u8> {
    let mut tag = b"sampler places".to_vec();
    if method == Method::RootSignature {
        tag.extend(GENERATION.to_le_bytes());
    }
    tag
}

/// What [`name_places`] gives.
#[derive(Debug, Default, PartialEq, Eq)]
struct Named {
    /// The name's bytes.
    bytes: Vec<u8>,
    /// Whether they hold this run's own number.
    run_own: bool,
    /// The samplers met that were not made yet, in their order: their
    /// places are now at the end of `made`.
    met: Vec<Words>,
}

/// [`places`]' name for `stages`: per stage with samplers `tag` ([`tag`]),
/// then each sampler's place in `made` (the samplers made, by place), and
/// `run` after a place [`every_run`]'s order does not give it.
fn name_places(
    tag: &[u8],
    every_run: &[Words],
    made: &mut Vec<Words>,
    stages: &[Vec<Words>],
    run: u128,
) -> Named {
    let mut named = Named::default();
    for stage in stages.iter().filter(|s| !s.is_empty()) {
        named.bytes.extend(tag);
        for w in stage {
            let place = made.iter().position(|m| m == w).unwrap_or_else(|| {
                made.push(*w);
                named.met.push(*w);
                made.len() - 1
            });
            named.bytes.extend((place as u32).to_le_bytes());
            if every_run.get(place) != Some(w) {
                named.bytes.extend(run.to_le_bytes());
                named.run_own = true;
            }
        }
    }
    named
}

thread_local! {
    /// A name [`places`] made on this thread since [`take_run_own`] holds
    /// this run's own number.
    static RUN_OWN: std::cell::Cell<bool> = const { std::cell::Cell::new(false) };
}

/// Whether a name [`places`] made on this thread since the last call holds
/// this run's own number: its blob is never read in a later run, which must
/// not pass the pipeline over for it (`super::manifest`).
pub(crate) fn take_run_own() -> bool {
    RUN_OWN.replace(false)
}

/// What [`places`] puts in this run's names, for the identity of the
/// pipelines' warm manifest (`super::manifest`): "unordered" where the
/// order does not matter or is not kept this run, else the order's places
/// as [`prime`] kept them, whole or up to a refused sampler
/// ([`identity_of`]).
pub(crate) fn identity() -> &'static [u8] {
    ORDER.get().map_or(b"unordered", |o| &o.identity)
}

/// [`identity`] for the order `every_run` made: the samplers past [`TITLE`]
/// are part of it, so a list changed between runs is another one, and so is
/// how many of [`TITLE`] it holds when it ends inside it. A run that placed
/// part of the order then never reads the manifest of one that placed more.
fn identity_of(every_run: &[Words]) -> Vec<u8> {
    let mut identity = b"title places".to_vec();
    if every_run.len() < TITLE.len() {
        identity.extend((every_run.len() as u32).to_le_bytes());
    }
    for w in every_run.get(TITLE.len()..).unwrap_or_default() {
        identity.extend(w.iter().flat_map(|v| v.to_le_bytes()));
    }
    identity
}

/// A number of this run's own.
fn run() -> u128 {
    static RUN: OnceLock<u128> = OnceLock::new();
    *RUN.get_or_init(|| std::time::UNIX_EPOCH.elapsed().map_or(0, |t| t.as_nanos()) ^ u128::from(std::process::id()) << 96)
}

fn nvidia(device: &ID3D12Device) -> bool {
    // SAFETY: plain calls on live objects.
    unsafe {
        CreateDXGIFactory2::<IDXGIFactory4>(DXGI_CREATE_FACTORY_FLAGS(0))
            .and_then(|f| f.EnumAdapterByLuid::<IDXGIAdapter1>(device.GetAdapterLuid()))
            .and_then(|a| a.GetDesc1())
            .is_ok_and(|d| d.VendorId == 0x10de)
    }
}

fn words(s: &StaticSampler) -> Words {
    let [u, v, w] = s.address;
    [
        s.filter,
        u,
        v,
        w,
        s.mip_lod_bias.to_bits(),
        s.max_anisotropy,
        s.comparison,
        s.border,
        s.min_lod.to_bits(),
        s.max_lod.to_bits(),
    ]
}

impl Made {
    /// Gives the driver `w` by `method`, and keeps what it was made in.
    fn make(
        &mut self,
        device: &ID3D12Device,
        w: &Words,
        method: Method,
    ) -> windows::core::Result<()> {
        match method {
            Method::RootSignature => self._roots.push(root_with(device, w)?),
            Method::Pipeline => {
                let (root, pipeline) = pipeline_with(device, w)?;
                self._roots.push(root);
                self._pipelines.push(pipeline);
            }
        }
        Ok(())
    }
}

/// `w` as the host is given it, at `s0`, seen by every stage.
fn sampler_desc(w: &Words) -> D3D12_STATIC_SAMPLER_DESC {
    D3D12_STATIC_SAMPLER_DESC {
        Filter: D3D12_FILTER(w[0] as i32),
        AddressU: D3D12_TEXTURE_ADDRESS_MODE(w[1] as i32),
        AddressV: D3D12_TEXTURE_ADDRESS_MODE(w[2] as i32),
        AddressW: D3D12_TEXTURE_ADDRESS_MODE(w[3] as i32),
        MipLODBias: f32::from_bits(w[4]),
        MaxAnisotropy: w[5],
        ComparisonFunc: D3D12_COMPARISON_FUNC(w[6] as i32),
        BorderColor: D3D12_STATIC_BORDER_COLOR(w[7] as i32),
        MinLOD: f32::from_bits(w[8]),
        MaxLOD: f32::from_bits(w[9]),
        ShaderRegister: 0,
        RegisterSpace: 0,
        ShaderVisibility: D3D12_SHADER_VISIBILITY_ALL,
    }
}

/// A root signature with the one static sampler `w`.
fn root_with(device: &ID3D12Device, w: &Words) -> windows::core::Result<ID3D12RootSignature> {
    let sampler = sampler_desc(w);
    let desc = D3D12_ROOT_SIGNATURE_DESC { NumStaticSamplers: 1, pStaticSamplers: &sampler, ..Default::default() };
    // SAFETY: the description points at `sampler`, which lives through the
    // call; the blob is read before it is released.
    unsafe {
        let mut blob: Option<ID3DBlob> = None;
        D3D12SerializeRootSignature(&desc, D3D_ROOT_SIGNATURE_VERSION_1, &mut blob, None)?;
        let blob = blob.ok_or_else(windows::core::Error::empty)?;
        let bytes = std::slice::from_raw_parts(blob.GetBufferPointer().cast::<u8>(), blob.GetBufferSize());
        device.CreateRootSignature(0, bytes)
    }
}

/// [`pipeline_with`]'s shaders: one samples through `s0`, the other compares
/// through it (for a sampler with a comparison filter); either writes what it
/// read, so that the compiler keeps the sampler.
const SAMPLE_SOURCE: &str = r"
Texture2D<float4> t : register(t0);
RWByteAddressBuffer o : register(u0);
SamplerState s : register(s0);
[numthreads(1, 1, 1)]
void main() { o.Store(0, asuint(t.SampleLevel(s, float2(0.5, 0.5), 0.0).x)); }
";
const COMPARE_SOURCE: &str = r"
Texture2D<float> t : register(t0);
RWByteAddressBuffer o : register(u0);
SamplerComparisonState s : register(s0);
[numthreads(1, 1, 1)]
void main() { o.Store(0, asuint(t.SampleCmpLevelZero(s, float2(0.5, 0.5), 0.5))); }
";

/// The code of [`pipeline_with`]'s shader, compiled once per process.
fn sampling_code(compare: bool) -> Option<&'static [u8]> {
    static SAMPLE: OnceLock<Option<Vec<u8>>> = OnceLock::new();
    static COMPARE: OnceLock<Option<Vec<u8>>> = OnceLock::new();
    let (cell, source) = if compare {
        (&COMPARE, COMPARE_SOURCE)
    } else {
        (&SAMPLE, SAMPLE_SOURCE)
    };
    cell.get_or_init(|| {
        crate::host::compile(
            source,
            windows::core::s!("main"),
            windows::core::s!("cs_5_1"),
        )
        .inspect_err(|e| {
            tracing::warn!(
                error = %e,
                compare,
                "static samplers: the pipelines' shader did not compile"
            )
        })
        .ok()
    })
    .as_deref()
}

/// A compute pipeline that samples through the one static sampler `w`, and
/// its root signature: under vkd3d-proton the driver gives `w` its place
/// when it compiles it. Never run.
fn pipeline_with(
    device: &ID3D12Device,
    w: &Words,
) -> windows::core::Result<(ID3D12RootSignature, ID3D12PipelineState)> {
    // The filter's reduction type (bits 7-8) is D3D12_FILTER_REDUCTION_TYPE_COMPARISON.
    let compare = (w[0] >> 7) & 3 == 1;
    let code = sampling_code(compare).ok_or_else(windows::core::Error::empty)?;
    let sampler = sampler_desc(w);
    let range = D3D12_DESCRIPTOR_RANGE1 {
        RangeType: D3D12_DESCRIPTOR_RANGE_TYPE_SRV,
        NumDescriptors: 1,
        BaseShaderRegister: 0,
        RegisterSpace: 0,
        Flags: D3D12_DESCRIPTOR_RANGE_FLAG_NONE,
        OffsetInDescriptorsFromTableStart: 0,
    };
    let params = [
        D3D12_ROOT_PARAMETER1 {
            ParameterType: D3D12_ROOT_PARAMETER_TYPE_DESCRIPTOR_TABLE,
            Anonymous: D3D12_ROOT_PARAMETER1_0 {
                DescriptorTable: D3D12_ROOT_DESCRIPTOR_TABLE1 {
                    NumDescriptorRanges: 1,
                    pDescriptorRanges: &range,
                },
            },
            ShaderVisibility: D3D12_SHADER_VISIBILITY_ALL,
        },
        D3D12_ROOT_PARAMETER1 {
            ParameterType: D3D12_ROOT_PARAMETER_TYPE_UAV,
            Anonymous: D3D12_ROOT_PARAMETER1_0 {
                Descriptor: D3D12_ROOT_DESCRIPTOR1 {
                    ShaderRegister: 0,
                    RegisterSpace: 0,
                    Flags: D3D12_ROOT_DESCRIPTOR_FLAG_NONE,
                },
            },
            ShaderVisibility: D3D12_SHADER_VISIBILITY_ALL,
        },
    ];
    let desc = D3D12_VERSIONED_ROOT_SIGNATURE_DESC {
        Version: D3D_ROOT_SIGNATURE_VERSION_1_1,
        Anonymous: D3D12_VERSIONED_ROOT_SIGNATURE_DESC_0 {
            Desc_1_1: D3D12_ROOT_SIGNATURE_DESC1 {
                NumParameters: params.len() as u32,
                pParameters: params.as_ptr(),
                NumStaticSamplers: 1,
                pStaticSamplers: &sampler,
                ..Default::default()
            },
        },
    };
    // SAFETY: the descriptions point at locals that live through the calls;
    // the blob is read in full before it is released; the pipeline's
    // description borrows `root` without a reference of its own, and `root`
    // outlives the call.
    unsafe {
        let mut blob: Option<ID3DBlob> = None;
        D3D12SerializeVersionedRootSignature(&desc, &mut blob, None)?;
        let blob = blob.ok_or_else(windows::core::Error::empty)?;
        let bytes =
            std::slice::from_raw_parts(blob.GetBufferPointer().cast::<u8>(), blob.GetBufferSize());
        let root: ID3D12RootSignature = device.CreateRootSignature(0, bytes)?;
        let pipeline_desc = D3D12_COMPUTE_PIPELINE_STATE_DESC {
            pRootSignature: std::mem::transmute_copy(&root),
            CS: D3D12_SHADER_BYTECODE {
                pShaderBytecode: code.as_ptr().cast(),
                BytecodeLength: code.len(),
            },
            ..Default::default()
        };
        let pipeline = device.CreateComputePipelineState(&pipeline_desc)?;
        Ok((root, pipeline))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sampler(w: &Words) -> StaticSampler {
        StaticSampler {
            filter: w[0],
            address: [w[1], w[2], w[3]],
            mip_lod_bias: f32::from_bits(w[4]),
            max_anisotropy: w[5],
            comparison: w[6],
            border: w[7],
            min_lod: f32::from_bits(w[8]),
            max_lod: f32::from_bits(w[9]),
        }
    }

    /// TITLE's places as released: blobs on players' disks are named by
    /// these places.
    ///
    /// Append only, like TITLE: a sampler appended to TITLE is appended here
    /// too. NEVER reorder, change or remove an entry of this copy or of
    /// TITLE to make [`the_released_places_are_kept`] pass. If a released
    /// place moves, every blob already on players' disks is read with its
    /// samplers in the wrong places: on native Windows NVIDIA the driver
    /// takes the blob anyway and the pipeline samples through other
    /// samplers, with no error (blocky shadows, dark skin). Moving a place
    /// needs a maintainer's decision and a Cache FULL release.
    const RELEASED: [Words; 27] = [
        [0x15, 0x3, 0x3, 0x3, 0x0, 0x1, 0x1, 0x0, 0x0, 0x41400000],
        [0x15, 0x1, 0x1, 0x1, 0x0, 0x1, 0x1, 0x0, 0x0, 0x41400000],
        [0x0, 0x3, 0x3, 0x3, 0x0, 0x1, 0x1, 0x0, 0x0, 0x41400000],
        [0x14, 0x3, 0x3, 0x3, 0x0, 0x1, 0x1, 0x0, 0x0, 0x41400000],
        [0x95, 0x4, 0x4, 0x3, 0x0, 0x1, 0x4, 0x2, 0x0, 0x41400000],
        [0x15, 0x4, 0x4, 0x3, 0x0, 0x1, 0x1, 0x2, 0x0, 0x41400000],
        [0x15, 0x4, 0x4, 0x4, 0x0, 0x1, 0x1, 0x0, 0x0, 0x41400000],
        [0x0, 0x1, 0x1, 0x1, 0x0, 0x1, 0x1, 0x0, 0x0, 0x41400000],
        [0x95, 0x3, 0x3, 0x3, 0x0, 0x1, 0x4, 0x0, 0x0, 0x41400000],
        [0x14, 0x1, 0x1, 0x1, 0x0, 0x1, 0x1, 0x0, 0x0, 0x41400000],
        [0x55, 0x1, 0x1, 0x1, 0x0, 0x4, 0x1, 0x0, 0x0, 0x41400000],
        [0x0, 0x4, 0x4, 0x4, 0x0, 0x1, 0x1, 0x0, 0x0, 0x41400000],
        [0x15, 0x3, 0x1, 0x1, 0x0, 0x1, 0x1, 0x0, 0x0, 0x41400000],
        [0x14, 0x1, 0x1, 0x4, 0x0, 0x1, 0x1, 0x0, 0x0, 0x41400000],
        [0x55, 0x4, 0x4, 0x4, 0x0, 0x4, 0x1, 0x0, 0x0, 0x41400000],
        [0x14, 0x4, 0x4, 0x4, 0x0, 0x1, 0x1, 0x0, 0x0, 0x41400000],
        [0x55, 0x3, 0x3, 0x3, 0x0, 0x4, 0x1, 0x0, 0x0, 0x41400000],
        [0x55, 0x3, 0x3, 0x3, 0x0, 0x8, 0x1, 0x0, 0x0, 0x41400000],
        [
            0x55, 0x1, 0x1, 0x1, 0xbfc00000, 0x2, 0x1, 0x0, 0x0, 0x41400000,
        ],
        [0x15, 0x4, 0x4, 0x4, 0x0, 0x1, 0x1, 0x2, 0x0, 0x41400000],
        [
            0x15, 0x1, 0x1, 0x1, 0xbf000000, 0x1, 0x1, 0x0, 0x0, 0x41400000,
        ],
        [0x15, 0x3, 0x4, 0x1, 0x0, 0x1, 0x1, 0x0, 0x0, 0x41400000],
        [0x15, 0x4, 0x4, 0x1, 0x0, 0x1, 0x1, 0x0, 0x0, 0x41400000],
        [0x0, 0x4, 0x4, 0x1, 0x0, 0x1, 0x1, 0x0, 0x0, 0x41400000],
        [0x15, 0x3, 0x3, 0x1, 0x0, 0x1, 0x1, 0x0, 0x0, 0x41400000],
        [0x15, 0x2, 0x2, 0x2, 0x0, 0x1, 0x1, 0x0, 0x0, 0x41400000],
        [0x0, 0x3, 0x3, 0x1, 0x0, 0x1, 0x1, 0x0, 0x0, 0x41400000],
    ];

    const _: () = assert!(
        TITLE.len() == RELEASED.len(),
        "TITLE and RELEASED differ in length: append a new sampler to both"
    );

    /// Moving a place would make every blob named by it sample through
    /// another sampler: only appending keeps them right.
    #[test]
    fn the_released_places_are_kept() {
        assert_eq!(
            TITLE, RELEASED,
            "a released static sampler place moved. NEVER reorder, change or remove an entry of \
             RELEASED or TITLE: append new samplers at the end of both. A moved place \
             makes every blob on players' disks sample through the wrong samplers on native \
             Windows NVIDIA, with no error (blocky shadows, dark skin); it needs a maintainer's \
             decision and a Cache FULL release"
        );
    }

    #[test]
    fn the_titles_samplers_are_distinct() {
        let distinct: std::collections::HashSet<_> = TITLE.iter().collect();
        assert_eq!(distinct.len(), TITLE.len());
    }

    /// A sampler outside [`TITLE`], told apart by its least LOD.
    fn other(n: u32) -> Words {
        [0x15, 3, 3, 3, 0, 1, 1, 0, n, 0x4140_0000]
    }

    const RUN: u128 = 0x1234_5678_9abc_def0_0fed_cba9_8765_4321;

    /// The tag of a stage's places under Wine ([`tag`]).
    const TAG: &[u8] = b"sampler places";

    /// The name bytes of one stage's samplers at `places` under Wine, with
    /// [`RUN`] after those flagged.
    fn expected(places: &[(u32, bool)]) -> Vec<u8> {
        tagged(TAG, places)
    }

    /// [`expected`] with the tag `tag`.
    fn tagged(tag: &[u8], places: &[(u32, bool)]) -> Vec<u8> {
        let mut name = tag.to_vec();
        for &(place, own) in places {
            name.extend(place.to_le_bytes());
            if own {
                name.extend(RUN.to_le_bytes());
            }
        }
        name
    }

    /// Only native Windows names take the [`GENERATION`]; under Wine the
    /// tag stays the one the names have had since the order.
    #[test]
    fn only_native_names_take_the_generation() {
        assert_eq!(tag(Method::Pipeline), TAG);
        assert_eq!(
            tag(Method::RootSignature),
            [TAG, &GENERATION.to_le_bytes()].concat()
        );
    }

    /// On native Windows a blob written by larp 1.2.2 to 1.2.6-rc.1 was
    /// named by `"sampler places"` and the places alone. With the
    /// [`GENERATION`] after the tag, the same root signature names another
    /// blob, so those are never read; a blob with no static samplers keeps
    /// its name. (The old bytes cannot come back either: under one root
    /// signature the sampler count is the same, so the new bytes are 4
    /// longer for every stage with samplers than old ones without a run's
    /// number, and those with one were never read.)
    #[test]
    fn generation_passes_over_earlier_blobs() {
        let root = b"a serialized root signature".as_slice();
        let named = |places: Vec<u8>| {
            super::super::blobs::name("compute", root, &Places::of(places), &[b"code"], "")
        };
        let native = every_run(&[]);
        let native_tag = tag(Method::RootSignature);
        let name = |stages: &[Vec<Words>]| {
            name_places(&native_tag, &native, &mut native.clone(), stages, RUN).bytes
        };
        for place in [0u32, 1, 7, 24, 25, 26] {
            let before = [TAG, &place.to_le_bytes()].concat();
            let now = name(&[vec![TITLE[place as usize]]]);
            assert_eq!(
                now,
                [TAG, &GENERATION.to_le_bytes(), &place.to_le_bytes()].concat()
            );
            assert_ne!(now, before);
            assert_ne!(named(now), named(before));
        }
        let two = name(&[vec![TITLE[3], TITLE[5]]]);
        assert_ne!(
            two,
            [TAG, &3u32.to_le_bytes(), &5u32.to_le_bytes()].concat()
        );
        assert_eq!(name(&[vec![other(1)]]).len(), 14 + 4 + 4 + 16);
        assert!(name(&[vec![]]).is_empty());
        assert_eq!(
            named(name(&[vec![]])),
            super::super::blobs::name("compute", root, &Places::none(), &[b"code"], "")
        );
    }

    /// The native names, generation and all: per stage with samplers the
    /// tag with the [`GENERATION`], then each place, with this run's number
    /// after one not in [`TITLE`]. A blob's name hashes the root signature
    /// and these bytes as one part, the same as the root signature followed
    /// by them.
    #[test]
    fn native_names_hold_the_generation_per_stage() {
        let native = every_run(&[]);
        let native_tag = [TAG, &GENERATION.to_le_bytes()].concat();
        let mut made = native.clone();
        let stages = [vec![TITLE[2], other(1)], vec![], vec![TITLE[0]]];
        let named = name_places(
            &tag(Method::RootSignature),
            &native,
            &mut made,
            &stages,
            RUN,
        );
        let place = TITLE.len() as u32;
        assert_eq!(
            named.bytes,
            [
                tagged(&native_tag, &[(2, false), (place, true)]),
                tagged(&native_tag, &[(0, false)])
            ]
            .concat()
        );
        assert!(named.run_own);
        assert_eq!(named.met, [other(1)]);
        let root = b"a serialized root signature".as_slice();
        assert_eq!(
            super::super::blobs::name(
                "compute",
                root,
                &Places::of(named.bytes.clone()),
                &[b"code"],
                ""
            ),
            super::super::blobs::name(
                "compute",
                &[root, &named.bytes].concat(),
                &Places::none(),
                &[b"code"],
                ""
            )
        );
    }

    /// The Wine names, through the tag [`places`] gives them: per stage with
    /// samplers the tag alone, then each place, with this run's number after
    /// one not in the order.
    #[test]
    fn wine_names_hold_no_generation() {
        let wine = every_run(&[other(1)]);
        let stages = [vec![other(1), other(2)], vec![], vec![TITLE[0]]];
        let named = name_places(
            &tag(Method::Pipeline),
            &wine,
            &mut wine.clone(),
            &stages,
            RUN,
        );
        let place = TITLE.len() as u32;
        assert_eq!(
            named.bytes,
            [
                expected(&[(place, false), (place + 1, true)]),
                expected(&[(0, false)])
            ]
            .concat()
        );
    }

    #[test]
    fn every_run_is_the_title_then_the_lists_others_each_once() {
        assert_eq!(every_run(&[]), TITLE);
        // A list may hold the title's samplers too, in the order met.
        let listed = [other(1), TITLE[3], other(2), TITLE[0], other(1)];
        assert_eq!(
            every_run(&listed),
            [&TITLE[..], &[other(1), other(2)]].concat()
        );
    }

    /// One [`places`] for both: the samplers of a list (Wine) come after the
    /// title's and leave the title's places, and so its names, as without a
    /// list (native Windows).
    #[test]
    fn the_titles_samplers_are_named_alike_with_a_list_and_without() {
        let native = every_run(&[]);
        let wine = every_run(&[other(1), other(2)]);
        for (i, w) in TITLE.iter().enumerate() {
            let stages = [vec![*w]];
            let without = name_places(TAG, &native, &mut native.clone(), &stages, RUN);
            let with = name_places(TAG, &wine, &mut wine.clone(), &stages, RUN);
            assert_eq!(without, with, "{i}");
            assert_eq!(without.bytes, expected(&[(i as u32, false)]));
            assert!(!without.run_own && without.met.is_empty());
        }
    }

    #[test]
    fn a_listed_sampler_has_its_place_from_the_start_of_every_run() {
        let order = every_run(&[other(1), other(2)]);
        let named = name_places(
            TAG,
            &order,
            &mut order.clone(),
            &[vec![other(2), TITLE[4]]],
            RUN,
        );
        assert_eq!(
            named.bytes,
            expected(&[(TITLE.len() as u32 + 1, false), (4, false)])
        );
        assert!(!named.run_own);
    }

    #[test]
    fn a_sampler_met_later_has_a_place_of_this_runs_own() {
        let order = every_run(&[]);
        let mut made = order.clone();
        let stages = [vec![TITLE[1], other(7)], vec![other(7)]];
        let named = name_places(TAG, &order, &mut made, &stages, RUN);
        let place = TITLE.len() as u32;
        assert_eq!(
            named.bytes,
            [
                expected(&[(1, false), (place, true)]),
                expected(&[(place, true)])
            ]
            .concat()
        );
        assert!(named.run_own);
        assert_eq!(named.met, [other(7)], "made once");
        assert_eq!(made.len(), TITLE.len() + 1);
        // Made now: met no more, still this run's own.
        let again = name_places(TAG, &order, &mut made, &[vec![other(7)]], RUN);
        assert!(again.run_own && again.met.is_empty());
        assert_eq!(again.bytes, expected(&[(place, true)]));
        assert_eq!(made.len(), TITLE.len() + 1);
    }

    /// [`place`] with a driver that refuses the sampler of `read` at
    /// `refusing` (none past the end): what it keeps, which samplers it gave
    /// the driver, and the refusal's index.
    fn placed(
        method: Method,
        read: &[Words],
        refusing: usize,
    ) -> (Option<Kept>, Vec<Words>, Option<usize>) {
        let mut asked = Vec::new();
        let placed = place(method, read, |w| {
            asked.push(*w);
            if asked.len() == refusing + 1 {
                Err("refused")
            } else {
                Ok(())
            }
        });
        match placed {
            Ok(keep) => (Some(keep), asked, None),
            Err(r) => {
                assert_eq!((r.why, r.error), (refused(method, r.at), "refused"));
                (r.kept(read), asked, Some(r.at))
            }
        }
    }

    /// [`prime`]'s loop gives the driver the order in turn and stops at the
    /// first refusal: natively it keeps the samplers before it; under Wine
    /// the order before a refused listed sampler, and no order for a refused
    /// title sampler. Taken whole, the order is kept whole.
    #[test]
    fn placing_stops_at_the_first_refusal() {
        let wine = every_run(&[other(1), other(2)]);
        for (method, read) in [
            (Method::RootSignature, TITLE.to_vec()),
            (Method::Pipeline, wine),
        ] {
            for refusing in 0..=read.len() {
                let (keep, asked, at) = placed(method, &read, refusing);
                assert_eq!(
                    asked,
                    read[..(refusing + 1).min(read.len())],
                    "{method:?} asked past {refusing}"
                );
                assert_eq!(at, (refusing < read.len()).then_some(refusing));
                let expected = if refusing == read.len() {
                    Some(whole(method, &read))
                } else if method == Method::Pipeline && refusing < TITLE.len() {
                    None
                } else {
                    Some(Kept {
                        every_run: read[..refusing].to_vec(),
                        listing: false,
                    })
                };
                assert_eq!(keep, expected, "{method:?} refused at {refusing}");
            }
        }
    }

    /// The order a run keeps is what [`places`] names by: the samplers made
    /// are set to the kept order, whatever they held, and the order read
    /// stays whole, so a refused sampler is never listed.
    #[test]
    fn an_order_holds_what_was_kept() {
        let read = every_run(&[other(1), other(2)]);
        let keep = kept(Refused::Prefix, &read, TITLE.len() + 1).expect("an order");
        let made = Made {
            samplers: vec![other(9)],
            _roots: Vec::new(),
            _pipelines: Vec::new(),
        };
        let order = order(Method::Pipeline, keep, read.clone(), made);
        assert_eq!(order.every_run, read[..TITLE.len() + 1]);
        assert_eq!(
            order.made.lock().expect("unpoisoned").samplers,
            read[..TITLE.len() + 1]
        );
        assert_eq!(order.read, read);
        assert_eq!(order.identity, identity_of(&read[..TITLE.len() + 1]));
        assert!(!order.listing);
        assert_eq!(order.method, Method::Pipeline);
    }

    /// An order set after a refusal names by what was kept: the refused
    /// sampler met at its own index is this run's, the ones before it are
    /// every run's.
    #[test]
    fn an_order_names_by_what_was_kept() {
        let at = TITLE.len() - 2;
        let (keep, _, _) = placed(Method::RootSignature, &TITLE, at);
        let made = Made {
            samplers: Vec::new(),
            _roots: Vec::new(),
            _pipelines: Vec::new(),
        };
        let order = order(
            Method::RootSignature,
            keep.expect("an order"),
            TITLE.to_vec(),
            made,
        );
        let mut made = order.made.lock().expect("unpoisoned").samplers.clone();
        let native_tag = tag(Method::RootSignature);
        let named = order.name(&mut made, &[vec![TITLE[at]], vec![TITLE[at - 1]]], RUN);
        assert_eq!(
            named.bytes,
            [
                tagged(&native_tag, &[(at as u32, true)]),
                tagged(&native_tag, &[(at as u32 - 1, false)])
            ]
            .concat()
        );
        assert!(named.run_own);
    }

    /// The driver refused the sampler of `read` at `at`, given to it by
    /// `method`, and an order is kept. The ones before it keep their places,
    /// so their blobs are shared with every run. It and the ones after it,
    /// met later in `read`'s order, are made once each and get this run's
    /// number, even where each is appended at its index in `read`. Nothing
    /// is listed after a refusal.
    fn check_refused_at(method: Method, read: &[Words], at: usize) {
        assert_eq!(refused(method, at), Refused::Prefix);
        let keep = kept(refused(method, at), read, at).expect("an order");
        assert_eq!(keep.every_run, read[..at], "refused at {at}");
        assert!(!keep.listing, "nothing listed behind a refused one");
        let tag_bytes = tag(method);
        let mut made = keep.every_run.clone();
        for (i, w) in read[..at].iter().enumerate() {
            let named = name_places(&tag_bytes, &keep.every_run, &mut made, &[vec![*w]], RUN);
            assert_eq!(
                named.bytes,
                tagged(&tag_bytes, &[(i as u32, false)]),
                "placed {i} of {at}"
            );
            assert!(!named.run_own && named.met.is_empty(), "placed {i} of {at}");
        }
        for (i, w) in read.iter().enumerate().skip(at) {
            let named = name_places(&tag_bytes, &keep.every_run, &mut made, &[vec![*w]], RUN);
            assert_eq!(
                named.bytes,
                tagged(&tag_bytes, &[(i as u32, true)]),
                "met {i} after a refusal at {at}"
            );
            assert!(named.run_own);
            assert_eq!(named.met, [*w], "made once");
            let again = name_places(&tag_bytes, &keep.every_run, &mut made, &[vec![*w]], RUN);
            assert_eq!(
                again.bytes, named.bytes,
                "met {i} again after a refusal at {at}"
            );
            assert!(again.met.is_empty());
        }
        assert_eq!(made, read);
    }

    #[test]
    fn a_native_refusal_of_the_next_to_last_keeps_the_places_before_it() {
        check_refused_at(Method::RootSignature, &TITLE, TITLE.len() - 2);
    }

    #[test]
    fn a_native_refusal_of_the_last_keeps_the_places_before_it() {
        check_refused_at(Method::RootSignature, &TITLE, TITLE.len() - 1);
    }

    #[test]
    fn a_native_refusal_anywhere_keeps_the_places_before_it() {
        for at in 0..TITLE.len() {
            check_refused_at(Method::RootSignature, &TITLE, at);
        }
    }

    /// Under Wine a refused listed sampler ends the order before it, the
    /// last one included; a refused title sampler keeps no order.
    #[test]
    fn a_wine_refusal_keeps_the_order_before_a_listed_sampler_only() {
        let read = every_run(&[other(1), other(2)]);
        for at in TITLE.len()..read.len() {
            check_refused_at(Method::Pipeline, &read, at);
        }
        for at in 0..TITLE.len() {
            assert_eq!(refused(Method::Pipeline, at), Refused::Unordered, "{at}");
            assert_eq!(kept(Refused::Unordered, &read, at), None);
        }
    }

    /// The refused sampler met later is appended at its own index in the
    /// order, yet its place there is this run's: the driver may have given
    /// the refused one a place, so a blob named by it would not be every
    /// run's.
    #[test]
    fn a_refused_sampler_met_at_its_index_is_this_runs() {
        let at = TITLE.len() - 2;
        let keep = kept(refused(Method::RootSignature, at), &TITLE, at).expect("an order");
        let native_tag = tag(Method::RootSignature);
        let mut made = keep.every_run.clone();
        let named = name_places(
            &native_tag,
            &keep.every_run,
            &mut made,
            &[vec![TITLE[at]]],
            RUN,
        );
        assert_eq!(made.len(), at + 1);
        assert_eq!(named.bytes, tagged(&native_tag, &[(at as u32, true)]));
        let both = name_places(
            &native_tag,
            &keep.every_run,
            &mut made,
            &[vec![TITLE[at - 1], TITLE[at]]],
            RUN,
        );
        assert_eq!(
            both.bytes,
            tagged(&native_tag, &[(at as u32 - 1, false), (at as u32, true)])
        );
    }

    /// Met out of order after a refusal, the later samplers land at places
    /// that may be another one's index in the order, or past a sampler not
    /// in it; every one of them is this run's.
    #[test]
    fn samplers_met_out_of_order_after_a_refusal_are_this_runs() {
        let at = TITLE.len() - 2;
        let keep = kept(Refused::Prefix, &TITLE, at).expect("an order");
        let native_tag = tag(Method::RootSignature);
        let mut made = keep.every_run.clone();
        let met = [other(1), TITLE[at + 1], TITLE[at]];
        for (i, w) in met.iter().enumerate() {
            let named = name_places(&native_tag, &keep.every_run, &mut made, &[vec![*w]], RUN);
            assert_eq!(
                named.bytes,
                tagged(&native_tag, &[((at + i) as u32, true)]),
                "met {i}th"
            );
        }
        assert_eq!(made[at..], met);
    }

    /// The manifest's identity is the same for every run that kept as much
    /// of the order, so a driver that refuses the same one at every start
    /// still keeps a warm manifest; it differs between a whole order and
    /// each part of it, so neither reads the other's.
    #[test]
    fn the_identity_tells_a_whole_order_from_each_part() {
        let native = TITLE.to_vec();
        let wine = every_run(&[other(1), other(2)]);
        for (method, read, from) in [
            (Method::RootSignature, native, 0),
            (Method::Pipeline, wine, TITLE.len()),
        ] {
            let mut seen = std::collections::HashSet::from([identity_of(&read)]);
            for at in from..read.len() {
                let identity = identity_of(
                    &kept(refused(method, at), &read, at)
                        .expect("an order")
                        .every_run,
                );
                let mut expected = b"title places".to_vec();
                if at < TITLE.len() {
                    expected.extend((at as u32).to_le_bytes());
                }
                for w in read.get(TITLE.len()..at).unwrap_or_default() {
                    expected.extend(w.iter().flat_map(|v| v.to_le_bytes()));
                }
                assert_eq!(identity, expected, "every run refused at {at}");
                assert!(
                    seen.insert(identity),
                    "{method:?} refused at {at}: another order's manifest"
                );
            }
        }
        assert_eq!(
            identity_of(&whole(Method::RootSignature, &TITLE).every_run),
            b"title places"
        );
    }

    /// A whole order is kept as it is; only under Wine are new samplers
    /// listed.
    #[test]
    fn a_whole_order_lists_new_samplers_under_wine_only() {
        let read = every_run(&[other(1)]);
        let wine = whole(Method::Pipeline, &read);
        assert_eq!(wine.every_run, read);
        assert!(wine.listing);
        assert!(!whole(Method::RootSignature, &TITLE).listing);
    }

    /// Only a sampler the driver took that the list and the title lack is
    /// listed; one already read (a refused one among them) is not again.
    #[test]
    fn only_new_samplers_are_listed() {
        let read = every_run(&[other(1)]);
        assert_eq!(
            unlisted(&[other(2), other(1), TITLE[0], other(3)], &read),
            [other(2), other(3)]
        );
        assert!(unlisted(&[], &read).is_empty());
    }

    #[test]
    fn stages_without_samplers_add_nothing() {
        let order = every_run(&[]);
        let named = name_places(
            TAG,
            &order,
            &mut order.clone(),
            &[vec![], vec![TITLE[2]], vec![]],
            RUN,
        );
        assert_eq!(named.bytes, expected(&[(2, false)]));
        assert_eq!(
            name_places(TAG, &order, &mut order.clone(), &[vec![], vec![]], RUN),
            Named::default()
        );
    }

    /// The places reach the blob's name: two pipelines alike but for a
    /// sampler's place are two blobs.
    #[test]
    fn a_blob_name_holds_the_places() {
        let order = every_run(&[]);
        let name = |w: Words| {
            let places =
                Places(name_places(TAG, &order, &mut order.clone(), &[vec![w]], RUN).bytes);
            super::super::blobs::name("compute", b"root", &places, &[b"dxil"], "")
        };
        assert_ne!(name(TITLE[0]), name(TITLE[1]));
        assert_ne!(
            name(TITLE[0]),
            super::super::blobs::name("compute", b"root", &Places::none(), &[b"dxil"], "")
        );
    }

    #[test]
    fn wine_orders_on_every_gpu_native_windows_on_nvidia_only() {
        assert_eq!(method(true, || false), Some(Method::Pipeline));
        assert_eq!(method(true, || true), Some(Method::Pipeline));
        assert_eq!(method(false, || true), Some(Method::RootSignature));
        assert_eq!(method(false, || false), None);
    }

    #[test]
    fn the_identity_is_the_orders() {
        assert_eq!(identity_of(&every_run(&[])), b"title places");
        let one = identity_of(&every_run(&[other(1)]));
        assert_ne!(one, b"title places");
        assert_ne!(one, identity_of(&every_run(&[other(2)])));
        assert_ne!(one, identity_of(&every_run(&[other(1), other(2)])));
    }

    #[test]
    fn a_sampler_reaches_the_host_as_the_title_gave_it() {
        let s = StaticSampler {
            filter: 0x55,
            address: [1, 2, 3],
            mip_lod_bias: -0.5,
            max_anisotropy: 4,
            comparison: 5,
            border: 2,
            min_lod: 1.0,
            max_lod: 12.0,
        };
        let d = sampler_desc(&words(&s));
        assert_eq!(
            (
                d.Filter.0,
                [d.AddressU.0, d.AddressV.0, d.AddressW.0],
                d.MipLODBias,
                d.MaxAnisotropy
            ),
            (0x55, [1, 2, 3], -0.5, 4)
        );
        assert_eq!(
            (d.ComparisonFunc.0, d.BorderColor.0, d.MinLOD, d.MaxLOD),
            (5, 2, 1.0, 12.0)
        );
    }

    /// Needs a GPU under Wine, or an NVIDIA card on native Windows, where
    /// [`prime`] makes the order: every sampler of it is accepted and has
    /// its index as its place; one not in it gets a name of this run's own.
    /// Skipped elsewhere.
    #[test]
    #[ignore = "needs a GPU under Wine, or an NVIDIA card on native Windows"]
    fn places_are_the_lists() {
        let device = &crate::host::host().expect("a device").device;
        if !crate::host::on_wine() && !nvidia(device) {
            assert_eq!(identity(), b"unordered");
            eprintln!("not NVIDIA on native Windows, static samplers are not primed; skipped");
            return;
        }
        // No pipeline cache folder here: no list, the title's order alone.
        assert_eq!(identity(), b"title places");
        let _ = take_run_own();
        // Under Wine the tag the names have had since the order, on native
        // Windows the generation after it.
        let tag = match ORDER.get().expect("primed").method {
            Method::Pipeline => TAG.to_vec(),
            Method::RootSignature => [TAG, &GENERATION.to_le_bytes()].concat(),
        };
        for (i, w) in TITLE.iter().enumerate() {
            let name = places(device, &[&[sampler(w)]]);
            assert_eq!(
                name.bytes(),
                [tag.as_slice(), &(i as u32).to_le_bytes()].concat()
            );
            assert!(!take_run_own(), "a listed sampler's place is every run's");
        }
        let mut other = TITLE[0];
        other[4] = 0.25f32.to_bits();
        let name = places(device, &[&[sampler(&other)]]);
        assert_eq!(name.bytes().len(), tag.len() + 4 + 16);
        assert!(take_run_own(), "one not listed has this run's own");
        assert!(!take_run_own(), "taken");
        assert_eq!(name.bytes(), places(device, &[&[sampler(&other)]]).bytes());
        assert!(take_run_own());
        assert!(places(device, &[]).bytes().is_empty());
        assert!(places(device, &[&[]]).bytes().is_empty());
        assert!(!take_run_own());
        // Samplers made past the list leave the identity as it was.
        assert_eq!(identity(), b"title places");
    }
}
