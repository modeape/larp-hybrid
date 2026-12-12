//! A DXIL module and its LLVM 3.7 bitcode, written with unabbreviated
//! records only (the format DXIL fixes; codes from LLVM's `LLVMBitCodes.h`).
//!
//! Values are symbolic while the module is built ([`V`]) and numbered when
//! it is written: functions, then constants (all at module level), then the
//! instructions of `main` in block order.

use std::collections::HashMap;
use std::hash::{BuildHasherDefault, Hasher};

pub mod opt;
mod pairs;

/// Fast, deterministic non-cryptographic hasher (FxHash) for internal lookup
/// tables that are never iterated (so output ordering never depends on hashes).
#[derive(Default)]
pub(super) struct FxHasher {
    hash: u64,
}

impl FxHasher {
    const K: u64 = 0x517c_c1b7_2722_0a95;

    #[inline]
    pub(super) fn add(&mut self, word: u64) {
        self.hash = (self.hash.rotate_left(5) ^ word).wrapping_mul(Self::K);
    }
}

impl Hasher for FxHasher {
    #[inline]
    fn finish(&self) -> u64 {
        self.hash
    }

    #[inline]
    fn write(&mut self, mut bytes: &[u8]) {
        while bytes.len() >= 8 {
            let w = u64::from_ne_bytes(bytes[..8].try_into().expect("8 bytes"));
            self.add(w);
            bytes = &bytes[8..];
        }
        if bytes.len() >= 4 {
            let w = u32::from_ne_bytes(bytes[..4].try_into().expect("4 bytes"));
            self.add(u64::from(w));
            bytes = &bytes[4..];
        }
        if bytes.len() >= 2 {
            let w = u16::from_ne_bytes(bytes[..2].try_into().expect("2 bytes"));
            self.add(u64::from(w));
            bytes = &bytes[2..];
        }
        if let Some(&b) = bytes.first() {
            self.add(u64::from(b));
        }
    }

    #[inline]
    fn write_u8(&mut self, i: u8) {
        self.add(u64::from(i));
    }
    #[inline]
    fn write_u16(&mut self, i: u16) {
        self.add(u64::from(i));
    }
    #[inline]
    fn write_u32(&mut self, i: u32) {
        self.add(u64::from(i));
    }
    #[inline]
    fn write_u64(&mut self, i: u64) {
        self.add(i);
    }
    #[inline]
    fn write_usize(&mut self, i: usize) {
        self.add(i as u64);
    }
    #[inline]
    fn write_i64(&mut self, i: i64) {
        self.add(i as u64);
    }
}

pub(super) type FxHashMap<K, V> = HashMap<K, V, BuildHasherDefault<FxHasher>>;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord)]
pub(crate) struct Ty(u32);

#[derive(Debug, Clone, PartialEq, Eq, Hash)]
enum TypeDef {
    Void,
    Int(u32),
    Half,
    Float,
    Double,
    /// Pointee and address space.
    Ptr(Ty, u32),
    Struct(Option<String>, Vec<Ty>),
    Array(u32, Ty),
    Func(Ty, Vec<Ty>),
}

/// A value: a global variable, a function, a module constant, or an
/// instruction result.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord)]
pub(crate) enum V {
    Global(u32),
    Func(u32),
    Const(u32),
    Inst(u32),
}

/// A global variable declaration (thread-group shared memory).
struct Global {
    name: String,
    ty: Ty,
    /// Its pointer type.
    ptr: Ty,
    space: u32,
    /// An internal constant with this initialiser (a constant table).
    init: Option<u32>,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash)]
enum Const {
    Int(i64),
    Half(u16),
    Float(u32),
    Undef,
    Aggregate(Vec<u32>),
}

/// LLVM binary opcodes (the same codes serve the float forms).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum Bin {
    Add = 0,
    Sub = 1,
    Mul = 2,
    UDiv = 3,
    SDiv = 4,
    URem = 5,
    Shl = 7,
    LShr = 8,
    AShr = 9,
    And = 10,
    Or = 11,
    Xor = 12,
}

/// `atomicrmw` operations.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum Rmw {
    Xchg = 0,
    Add = 1,
    Sub = 2,
    And = 3,
    Or = 5,
    Xor = 6,
    Max = 7,
    Min = 8,
    UMax = 9,
    UMin = 10,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum Cast {
    Trunc = 0,
    ZExt = 1,
    SExt = 2,
    FpToUi = 3,
    FpToSi = 4,
    UiToFp = 5,
    SiToFp = 6,
    FpExt = 8,
    Bitcast = 11,
}

/// Compare predicates: floats 0-15, integers 32-41.
pub(crate) mod pred {
    // FALSE and TRUE are not emitted: WARP removes its device on them (and
    // DXC folds them away), so constant compares lower as constants.
    #[allow(dead_code)]
    pub const FALSE: u8 = 0;
    pub const OEQ: u8 = 1;
    pub const OGT: u8 = 2;
    pub const OGE: u8 = 3;
    pub const OLT: u8 = 4;
    pub const OLE: u8 = 5;
    // Not emitted: the AMD D3D12 driver treats it as UNE, so `v_cmp_lg`
    // lowers as OLT | OGT instead.
    #[allow(dead_code)]
    pub const ONE: u8 = 6;
    pub const ORD: u8 = 7;
    pub const UNO: u8 = 8;
    pub const UEQ: u8 = 9;
    pub const UGT: u8 = 10;
    pub const UGE: u8 = 11;
    pub const ULT: u8 = 12;
    pub const ULE: u8 = 13;
    pub const UNE: u8 = 14;
    #[allow(dead_code)]
    pub const TRUE: u8 = 15;
    pub const EQ: u8 = 32;
    pub const NE: u8 = 33;
    pub const IUGT: u8 = 34;
    pub const IUGE: u8 = 35;
    pub const IULT: u8 = 36;
    pub const IULE: u8 = 37;
    pub const SGT: u8 = 38;
    pub const SGE: u8 = 39;
    pub const SLT: u8 = 40;
    pub const SLE: u8 = 41;
}

#[derive(Debug, Clone)]
enum Op {
    Bin(Bin, V, V),
    Cast(Cast, V),
    Cmp(u8, V, V),
    Select(V, V, V),
    Extract(V, u32),
    Call(u32, Vec<V>),
    /// Filled in later: (value, block).
    Phi(Vec<(V, usize)>),
    /// `getelementptr` over the pointee type, from a pointer.
    Gep(Ty, V, Vec<V>),
    Load(V),
    /// Pointer, value.
    Store(V, V),
    AtomicRmw(Rmw, V, V),
    /// Pointer, expected, new; returns `{i32, i1}`.
    CmpXchg(V, V, V),
}

#[derive(Debug, Clone)]
struct Inst {
    ty: Ty,
    op: Op,
    /// LLVM 3.7 `FastMathFlags` for float `Op::Bin` (0 = strict IEEE).
    flags: u8,
}

#[derive(Debug, Clone, Copy)]
pub(crate) enum Term {
    Br(usize),
    CondBr(V, usize, usize),
    Ret,
}

#[derive(Debug, Clone, Default)]
struct Block {
    phis: Vec<u32>,
    body: Vec<u32>,
    term: Option<Term>,
}

/// Function attributes of a `dx.op` declaration.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum Attr {
    ReadNone = 1,
    NoUnwind = 2,
    ReadOnly = 3,
    /// Barriers.
    NoDuplicate = 4,
}

struct Func {
    name: String,
    ty: Ty,
    attr: Option<Attr>,
    body: bool,
}

/// A metadata node operand.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) struct Md(u32);

enum MdDef {
    Str(String),
    Value(Ty, V),
    Node(Vec<Option<Md>>),
}

#[derive(Default)]
pub(crate) struct Module {
    types: Vec<TypeDef>,
    type_ids: FxHashMap<TypeDef, u32>,
    /// Cached primitive type ids, populated on first insertion so `types` order
    /// is unchanged while hot queries (`i32`, `bool`, `void`, `f32`) avoid hashing.
    ty_void: Option<Ty>,
    ty_i1: Option<Ty>,
    ty_i8: Option<Ty>,
    ty_i32: Option<Ty>,
    ty_f32: Option<Ty>,
    consts: Vec<(Ty, Const)>,
    const_ids: FxHashMap<(Ty, Const), u32>,
    globals: Vec<Global>,
    funcs: Vec<Func>,
    func_ids: FxHashMap<String, u32>,
    insts: Vec<Inst>,
    blocks: Vec<Block>,
    mds: Vec<MdDef>,
    named: Vec<(String, Vec<Md>)>,
}

impl Module {
    fn ty(&mut self, def: TypeDef) -> Ty {
        if let Some(&t) = self.type_ids.get(&def) {
            return Ty(t);
        }
        let t = Ty(self.types.len() as u32);
        match def {
            TypeDef::Void => self.ty_void = Some(t),
            TypeDef::Int(1) => self.ty_i1 = Some(t),
            TypeDef::Int(8) => self.ty_i8 = Some(t),
            TypeDef::Int(32) => self.ty_i32 = Some(t),
            TypeDef::Float => self.ty_f32 = Some(t),
            _ => {}
        }
        self.types.push(def.clone());
        self.type_ids.insert(def, t.0);
        t
    }

    pub fn void(&mut self) -> Ty {
        if let Some(t) = self.ty_void {
            return t;
        }
        self.ty(TypeDef::Void)
    }
    pub fn int(&mut self, bits: u32) -> Ty {
        match bits {
            1 => {
                if let Some(t) = self.ty_i1 {
                    return t;
                }
            }
            8 => {
                if let Some(t) = self.ty_i8 {
                    return t;
                }
            }
            32 => {
                if let Some(t) = self.ty_i32 {
                    return t;
                }
            }
            _ => {}
        }
        self.ty(TypeDef::Int(bits))
    }
    pub fn half(&mut self) -> Ty {
        self.ty(TypeDef::Half)
    }
    pub fn float(&mut self) -> Ty {
        if let Some(t) = self.ty_f32 {
            return t;
        }
        self.ty(TypeDef::Float)
    }
    pub fn double(&mut self) -> Ty {
        self.ty(TypeDef::Double)
    }
    pub fn ptr(&mut self, to: Ty) -> Ty {
        self.ty(TypeDef::Ptr(to, 0))
    }
    pub fn ptr_in(&mut self, to: Ty, space: u32) -> Ty {
        self.ty(TypeDef::Ptr(to, space))
    }
    pub fn array(&mut self, n: u32, of: Ty) -> Ty {
        self.ty(TypeDef::Array(n, of))
    }
    pub fn named_struct(&mut self, name: &str, fields: Vec<Ty>) -> Ty {
        self.ty(TypeDef::Struct(Some(name.into()), fields))
    }
    pub fn func_ty(&mut self, ret: Ty, params: Vec<Ty>) -> Ty {
        self.ty(TypeDef::Func(ret, params))
    }

    fn is_void(&self, t: Ty) -> bool {
        self.types[t.0 as usize] == TypeDef::Void
    }

    fn constant(&mut self, ty: Ty, c: Const) -> V {
        let key = (ty, c);
        if let Some(&i) = self.const_ids.get(&key) {
            return V::Const(i);
        }
        let i = self.consts.len() as u32;
        self.consts.push(key.clone());
        self.const_ids.insert(key, i);
        V::Const(i)
    }

    pub fn int_const(&mut self, ty: Ty, v: i64) -> V {
        self.constant(ty, Const::Int(v))
    }
    pub fn i32(&mut self, v: u32) -> V {
        let t = self.int(32);
        self.int_const(t, i64::from(v as i32))
    }
    pub fn i8(&mut self, v: u8) -> V {
        let t = self.int(8);
        self.int_const(t, i64::from(v as i8))
    }
    pub fn bool(&mut self, v: bool) -> V {
        let t = self.int(1);
        self.int_const(t, -i64::from(v))
    }
    pub fn f16(&mut self, bits: u16) -> V {
        let t = self.half();
        self.constant(t, Const::Half(bits))
    }
    pub fn f32(&mut self, bits: u32) -> V {
        let t = self.float();
        self.constant(t, Const::Float(bits))
    }
    pub fn undef(&mut self, ty: Ty) -> V {
        self.constant(ty, Const::Undef)
    }
    /// A constant struct or array of constants.
    pub fn aggregate(&mut self, ty: Ty, fields: &[V]) -> V {
        let ids = fields
            .iter()
            .map(|f| match f {
                V::Const(i) => *i,
                _ => panic!("aggregate of a non-constant"),
            })
            .collect();
        self.constant(ty, Const::Aggregate(ids))
    }

    /// The value of an integer constant; `None` for anything else.
    pub fn int_value(&self, v: V) -> Option<i64> {
        match v {
            V::Const(i) => match self.consts[i as usize].1 {
                Const::Int(x) => Some(x),
                _ => None,
            },
            _ => None,
        }
    }

    /// The value of an f32 constant (unwrapping `bitcast` from `i32`); `None` for anything else.
    pub fn float_k(&self, mut v: V) -> Option<f32> {
        loop {
            match v {
                V::Const(i) => {
                    return match self.consts[i as usize].1 {
                        Const::Float(bits) => Some(f32::from_bits(bits)),
                        Const::Int(bits)
                            if matches!(self.types[self.consts[i as usize].0.0 as usize], TypeDef::Int(32)) =>
                        {
                            Some(f32::from_bits(bits as u32))
                        }
                        _ => None,
                    };
                }
                V::Inst(i) => match self.insts[i as usize].op {
                    Op::Cast(Cast::Bitcast, inner) => v = inner,
                    _ => return None,
                },
                _ => return None,
            }
        }
    }

    /// Sound upper bound on the unsigned 32-bit value of `v` (never
    /// underestimates; returns `u32::MAX` when unknown or `depth == 0`).
    pub fn known_u32_max(&self, v: V, depth: u32) -> u32 {
        let mut visiting = Vec::new();
        self.known_u32_max_inner(v, depth, &mut visiting)
    }

    fn known_u32_max_inner(&self, v: V, depth: u32, visiting: &mut Vec<u32>) -> u32 {
        if let Some((bits, k)) = self.int_k(v) {
            return if bits <= 32 { k as u32 } else { u32::MAX };
        }
        if depth == 0 {
            return u32::MAX;
        }
        let V::Inst(idx) = v else {
            return u32::MAX;
        };
        let TypeDef::Int(bits) = self.types[self.insts[idx as usize].ty.0 as usize] else {
            return u32::MAX;
        };
        if bits > 32 {
            return u32::MAX;
        }
        let type_max = if bits < 32 { (1u32 << bits) - 1 } else { u32::MAX };
        let next = depth - 1;
        let bound = match &self.insts[idx as usize].op {
            Op::Cast(Cast::ZExt, x) => match self.types[self.type_of(*x).0 as usize] {
                TypeDef::Int(b) if b < 32 => {
                    let bits_max = (1u32 << b) - 1;
                    self.known_u32_max_inner(*x, next, visiting).min(bits_max)
                }
                TypeDef::Int(32) => self.known_u32_max_inner(*x, next, visiting),
                _ => type_max,
            },
            Op::Cast(Cast::Trunc, x) => self.known_u32_max_inner(*x, next, visiting),
            Op::Bin(Bin::And, x, y) => self
                .known_u32_max_inner(*x, next, visiting)
                .min(self.known_u32_max_inner(*y, next, visiting)),
            Op::Bin(Bin::LShr, x, y) => match self.int_k(*y) {
                Some((_, s)) if s < u64::from(bits) => {
                    self.known_u32_max_inner(*x, next, visiting).min(type_max) >> (s as u32)
                }
                Some(_) => type_max,
                None => self.known_u32_max_inner(*x, next, visiting),
            },
            Op::Bin(Bin::Shl, x, y) => match self.int_k(*y) {
                Some((_, s)) if s < u64::from(bits) => {
                    let shifted = u64::from(self.known_u32_max_inner(*x, next, visiting)) << s;
                    if shifted <= u64::from(type_max) {
                        shifted as u32
                    } else {
                        type_max & !((1u32 << (s as u32)) - 1)
                    }
                }
                _ => type_max,
            },
            Op::Bin(Bin::Add, x, y) => {
                let sum = u64::from(self.known_u32_max_inner(*x, next, visiting))
                    + u64::from(self.known_u32_max_inner(*y, next, visiting));
                if sum <= u64::from(type_max) {
                    sum as u32
                } else {
                    type_max
                }
            }
            Op::Bin(Bin::Sub, x, y) => {
                if self.int_k(*y).is_some_and(|(_, k)| k == 0) {
                    self.known_u32_max_inner(*x, next, visiting)
                } else if self.int_k(*y).is_some_and(|(_, k)| k == 1)
                    && let V::Inst(sx) = *x
                    && let Op::Bin(Bin::Shl, one, w) = self.insts[sx as usize].op
                    && self.int_k(one).is_some_and(|(_, k)| k == 1)
                {
                    let mw = self.known_u32_max_inner(w, next, visiting);
                    if mw < bits {
                        (1u32 << mw) - 1
                    } else {
                        type_max
                    }
                } else {
                    type_max
                }
            }
            Op::Bin(Bin::Mul, x, y) => {
                let prod = u64::from(self.known_u32_max_inner(*x, next, visiting))
                    * u64::from(self.known_u32_max_inner(*y, next, visiting));
                if prod <= u64::from(type_max) {
                    prod as u32
                } else {
                    type_max
                }
            }
            Op::Bin(Bin::Or, x, y) => {
                let ma = self.known_u32_max_inner(*x, next, visiting);
                let mb = self.known_u32_max_inner(*y, next, visiting);
                if ma == 0 {
                    mb
                } else if mb == 0 {
                    ma
                } else {
                    u32::MAX >> (ma | mb).leading_zeros()
                }
            }
            Op::Bin(Bin::UDiv, x, y) => match self.int_k(*y) {
                Some((_, d)) if d > 0 && d <= u64::from(type_max) => {
                    self.known_u32_max_inner(*x, next, visiting) / (d as u32)
                }
                _ => type_max,
            },
            Op::Bin(Bin::URem, _, y) => match self.int_k(*y) {
                Some((_, d)) if d > 0 && d <= u64::from(type_max) => (d as u32) - 1,
                _ => type_max,
            },
            Op::Select(cond, x, y) => {
                if let Some((1, k)) = self.int_k(*cond) {
                    if k != 0 {
                        self.known_u32_max_inner(*x, next, visiting)
                    } else {
                        self.known_u32_max_inner(*y, next, visiting)
                    }
                } else if let V::Inst(ci) = *cond
                    && let Op::Cmp(p, ca, cb) = self.insts[ci as usize].op
                    && let Some((cb_bits, k)) = self.int_k(cb)
                    && cb_bits <= 32
                    && matches!(self.types[self.type_of(ca).0 as usize], TypeDef::Int(ab) if ab <= 32)
                    && self.known_u32_max_inner(ca, next, visiting) < k as u32
                {
                    match p {
                        pred::IUGE => self.known_u32_max_inner(*y, next, visiting),
                        pred::IULT => self.known_u32_max_inner(*x, next, visiting),
                        _ => self
                            .known_u32_max_inner(*x, next, visiting)
                            .max(self.known_u32_max_inner(*y, next, visiting)),
                    }
                } else {
                    self.known_u32_max_inner(*x, next, visiting)
                        .max(self.known_u32_max_inner(*y, next, visiting))
                }
            }
            Op::Phi(inc) => {
                if inc.is_empty() || visiting.contains(&idx) {
                    return type_max;
                }
                visiting.push(idx);
                let mut best = 0u32;
                for &(val, _) in inc {
                    best = best.max(self.known_u32_max_inner(val, next, visiting));
                    if best >= type_max {
                        break;
                    }
                }
                visiting.pop();
                best
            }
            Op::Call(f, args) => {
                let name = self.funcs[*f as usize].name.as_str();
                if name == "dx.op.binary.i32" && args.len() == 3 {
                    match self.int_value(args[0]) {
                        // UMin (40): min of both bounds.
                        Some(40) => self
                            .known_u32_max_inner(args[1], next, visiting)
                            .min(self.known_u32_max_inner(args[2], next, visiting)),
                        // UMax (39): max of both bounds.
                        Some(39) => self
                            .known_u32_max_inner(args[1], next, visiting)
                            .max(self.known_u32_max_inner(args[2], next, visiting)),
                        _ => type_max,
                    }
                } else if name == "dx.op.tertiary.i32"
                    && args.len() == 4
                    && self.int_value(args[0]) == Some(51)
                {
                    // Ubfe (51): unsigned bitfield extract of `width` bits.
                    match self.int_k(args[1]) {
                        Some((_, 0)) => 0,
                        Some((_, w)) if w < 32 => (1u32 << (w as u32)) - 1,
                        _ => type_max,
                    }
                } else if (name == "dx.op.flattenedThreadIdInGroup.i32"
                    || name == "dx.op.flattenedThreadIdInGroup")
                    && args.first().and_then(|&a| self.int_value(a)) == Some(96)
                {
                    1023
                } else if (name == "dx.op.threadIdInGroup.i32" || name == "dx.op.threadIdInGroup")
                    && args.first().and_then(|&a| self.int_value(a)) == Some(95)
                {
                    1023
                } else if name == "dx.op.waveGetLaneIndex"
                    && args.first().and_then(|&a| self.int_value(a)) == Some(111)
                {
                    127
                } else if name == "dx.op.unaryBits.i32"
                    && args.len() == 2
                    && self.int_value(args[0]) == Some(31)
                {
                    // Countbits (31): popcount of a 32-bit integer is in 0..=32.
                    32
                } else {
                    type_max
                }
            }
            _ => type_max,
        };
        bound.min(type_max)
    }

    /// Provable power-of-2 byte alignment of an integer value `v`, capped at 16
    /// (returns one of `1, 2, 4, 8, 16`).
    pub(crate) fn known_align(&self, v: V, depth: u32) -> u32 {
        let mut visiting = Vec::new();
        self.known_align_inner(v, depth, &mut visiting)
    }

    fn known_align_inner(&self, v: V, depth: u32, visiting: &mut Vec<u32>) -> u32 {
        if let Some((_, k)) = self.int_k(v) {
            return if k == 0 {
                16
            } else {
                1u32 << k.trailing_zeros().min(4)
            };
        }
        if depth == 0 {
            return 1;
        }
        let V::Inst(idx) = v else {
            return 1;
        };
        let next = depth - 1;
        match &self.insts[idx as usize].op {
            Op::Bin(Bin::Shl, x, y) => match self.int_k(*y) {
                Some((_, s)) => {
                    let s = (s.min(4)) as u32;
                    let base = self.known_align_inner(*x, next, visiting);
                    (base << s).min(16)
                }
                None => self.known_align_inner(*x, next, visiting),
            },
            Op::Bin(Bin::And, x, y) => self
                .known_align_inner(*x, next, visiting)
                .max(self.known_align_inner(*y, next, visiting)),
            Op::Bin(Bin::Add | Bin::Sub | Bin::Or | Bin::Xor, x, y) => self
                .known_align_inner(*x, next, visiting)
                .min(self.known_align_inner(*y, next, visiting)),
            Op::Bin(Bin::Mul, x, y) => {
                let a = self.known_align_inner(*x, next, visiting);
                let b = self.known_align_inner(*y, next, visiting);
                a.saturating_mul(b).min(16)
            }
            Op::Select(_, x, y) => self
                .known_align_inner(*x, next, visiting)
                .min(self.known_align_inner(*y, next, visiting)),
            Op::Phi(inc) => {
                if inc.is_empty() || visiting.contains(&idx) {
                    return 1;
                }
                visiting.push(idx);
                let mut best = 16u32;
                for &(val, _) in inc {
                    best = best.min(self.known_align_inner(val, next, visiting));
                    if best <= 1 {
                        break;
                    }
                }
                visiting.pop();
                best
            }
            Op::Call(f, args)
                if self.funcs[*f as usize].name == "dx.op.binary.i32"
                    && args.len() == 3
                    && matches!(self.int_value(args[0]), Some(39 | 40)) =>
            {
                self.known_align_inner(args[1], next, visiting)
                    .min(self.known_align_inner(args[2], next, visiting))
            }
            _ => 1,
        }
    }

    /// Whether `v` is a provably finite, non-zero, normal `f32` value (never 0,
    /// subnormal, Inf, or NaN).
    pub fn is_provably_nonzero_finite_f32(&self, v: V) -> bool {
        if self.is_provably_nonzero_finite_f32_rec(v, 4) {
            return true;
        }
        let mut min_vis = Vec::new();
        if self
            .min_val_f32(v, 6, &mut min_vis)
            .is_some_and(|lo| lo >= 1e-30)
        {
            let mut max_vis = Vec::new();
            if self.max_abs_f32(v, 6, &mut max_vis).is_some() {
                return true;
            }
        }
        false
    }

    fn is_provably_nonzero_finite_f32_rec(&self, v: V, depth: u32) -> bool {
        if self.float_k(v).is_some_and(|k| k.is_normal()) {
            return true;
        }
        if depth == 0 {
            return false;
        }
        let V::Inst(idx) = v else {
            return false;
        };
        let next = depth - 1;
        match &self.insts[idx as usize].op {
            Op::Cast(Cast::Bitcast, inner) => {
                if self.types[self.type_of(*inner).0 as usize] == TypeDef::Float {
                    return self.is_provably_nonzero_finite_f32_rec(*inner, next);
                }
                if let V::Inst(j) = *inner
                    && let Op::Cast(Cast::Bitcast, f) = self.insts[j as usize].op
                    && self.types[self.type_of(f).0 as usize] == TypeDef::Float
                {
                    return self.is_provably_nonzero_finite_f32_rec(f, next);
                }
                false
            }
            Op::Select(_, x, y) => {
                self.is_provably_nonzero_finite_f32_rec(*x, next)
                    && self.is_provably_nonzero_finite_f32_rec(*y, next)
            }
            Op::Bin(Bin::Sub, a, b)
                if self.types[self.insts[idx as usize].ty.0 as usize] == TypeDef::Float =>
            {
                self.float_k(*a).is_some_and(|k| k == 0.0)
                    && self.is_provably_nonzero_finite_f32_rec(*b, next)
            }
            Op::Call(f, args) => {
                self.funcs[*f as usize].name == "dx.op.unary.f32"
                    && args.len() == 2
                    && self.int_value(args[0]) == Some(6)
                    && self.is_provably_nonzero_finite_f32_rec(args[1], next)
            }
            _ => false,
        }
    }

    /// Whether `agg` is a `dx.op.sampleCmp.f32` (64) or `dx.op.sampleCmpLevelZero.f32` (65) call.
    fn is_sample_cmp_call(&self, agg: V) -> bool {
        let V::Inst(j) = agg else { return false };
        let Op::Call(f, args) = &self.insts[j as usize].op else {
            return false;
        };
        let name = self.funcs[*f as usize].name.as_str();
        (name == "dx.op.sampleCmp.f32" && args.first().and_then(|&a| self.int_value(a)) == Some(64))
            || (name == "dx.op.sampleCmpLevelZero.f32"
                && args.first().and_then(|&a| self.int_value(a)) == Some(65))
    }

    /// Sound finite `f64` lower bound `lo` on `v` (`v >= lo` for all runtime
    /// bit patterns; `v` is provably NEVER `NaN` and NEVER `-Inf`, though `+Inf`
    /// is permitted).
    pub fn min_val_f32(&self, v: V, depth: u32, visiting: &mut Vec<u32>) -> Option<f64> {
        const MAX_ARITH_BOUND: f64 = 1e35;
        const ROUND_DOWN: f64 = 1.0 - 1e-6;
        const ROUND_UP: f64 = 1.0 + 1e-6;

        if let Some(k) = self.float_k(v) {
            return k.is_finite().then(|| f64::from(k));
        }
        if depth == 0 {
            return None;
        }
        let V::Inst(idx) = v else {
            return None;
        };
        let is_f32 = self.types[self.insts[idx as usize].ty.0 as usize] == TypeDef::Float;
        let next = depth - 1;
        match &self.insts[idx as usize].op {
            Op::Cast(Cast::UiToFp, _) if is_f32 => Some(0.0),
            Op::Cast(Cast::Bitcast, inner) => {
                if self.types[self.type_of(*inner).0 as usize] == TypeDef::Float {
                    return self.min_val_f32(*inner, next, visiting);
                }
                if let V::Inst(j) = *inner
                    && let Op::Cast(Cast::Bitcast, f) = self.insts[j as usize].op
                    && self.types[self.type_of(f).0 as usize] == TypeDef::Float
                {
                    return self.min_val_f32(f, next, visiting);
                }
                None
            }
            Op::Extract(agg, lane) if is_f32 && *lane < 4 && self.is_sample_cmp_call(*agg) => {
                Some(0.0)
            }
            Op::Select(_, x, y) if is_f32 => {
                let lx = self.min_val_f32(*x, next, visiting)?;
                let ly = self.min_val_f32(*y, next, visiting)?;
                Some(lx.min(ly))
            }
            Op::Phi(inc) if is_f32 => {
                if inc.is_empty() || visiting.contains(&idx) {
                    return None;
                }
                visiting.push(idx);
                let mut best = f64::INFINITY;
                let mut ok = true;
                for &(val, _) in inc {
                    if let Some(lo) = self.min_val_f32(val, next, visiting) {
                        best = best.min(lo);
                    } else {
                        ok = false;
                        break;
                    }
                }
                visiting.pop();
                (ok && best.is_finite()).then_some(best)
            }
            Op::Bin(Bin::Add, a, b) if is_f32 => {
                let la = self.min_val_f32(*a, next, visiting)?;
                let lb = self.min_val_f32(*b, next, visiting)?;
                let raw = la + lb;
                let lo = if la >= 0.0 && lb >= 0.0 {
                    (raw * ROUND_DOWN).max(la.max(lb))
                } else if raw >= 0.0 {
                    raw * ROUND_DOWN
                } else {
                    raw * ROUND_UP
                };
                (lo.is_finite() && lo >= -MAX_ARITH_BOUND).then_some(lo)
            }
            Op::Bin(Bin::Sub, a, b) if is_f32 => {
                let la = self.min_val_f32(*a, next, visiting)?;
                let mut max_vis = Vec::new();
                let mb = self.max_abs_f32(*b, next, &mut max_vis)?;
                let raw = la - mb;
                let lo = if raw >= 0.0 {
                    raw * ROUND_DOWN
                } else {
                    raw * ROUND_UP
                };
                (lo.is_finite() && lo >= -MAX_ARITH_BOUND).then_some(lo)
            }
            Op::Bin(Bin::Mul, a, b) if is_f32 => {
                if a == b {
                    let mut max_vis = Vec::new();
                    if self.max_abs_f32(*a, next, &mut max_vis).is_some() {
                        return Some(0.0);
                    }
                }
                let la = self.min_val_f32(*a, next, visiting)?;
                let lb = self.min_val_f32(*b, next, visiting)?;
                if la >= 0.0 && lb >= 0.0 {
                    let both_pos = la >= 1e-30 && lb >= 1e-30;
                    let both_finite = if both_pos {
                        true
                    } else {
                        let mut va = Vec::new();
                        let mut vb = Vec::new();
                        self.max_abs_f32(*a, next, &mut va).is_some()
                            && self.max_abs_f32(*b, next, &mut vb).is_some()
                    };
                    if both_finite {
                        let prod = la * lb;
                        let lo = if prod < 1e-35 { 0.0 } else { prod * ROUND_DOWN };
                        return (lo.is_finite()).then_some(lo);
                    }
                }
                None
            }
            Op::Call(f, args) => {
                let name = self.funcs[*f as usize].name.as_str();
                if name == "dx.op.unary.f32" && args.len() == 2 {
                    match self.int_value(args[0]) {
                        // Saturate: always in [0, 1].
                        Some(7) => Some(0.0),
                        // FAbs of finite: always >= 0.
                        Some(6) => {
                            let mut max_vis = Vec::new();
                            self.max_abs_f32(args[1], next, &mut max_vis).map(|_| 0.0)
                        }
                        // Sqrt of non-negative: >= 0 (and >= sqrt(lo) when lo >= 1e-30).
                        Some(24) => {
                            let lo = self.min_val_f32(args[1], next, visiting)?;
                            if lo >= 1e-30 {
                                Some(lo.sqrt() * ROUND_DOWN)
                            } else if lo >= 0.0 {
                                Some(0.0)
                            } else {
                                None
                            }
                        }
                        // Rsqrt of positive: >= 0 (and >= 1/sqrt(ma) when finite).
                        Some(25) => {
                            let lo = self.min_val_f32(args[1], next, visiting)?;
                            if lo >= 1e-30 {
                                let mut max_vis = Vec::new();
                                if let Some(ma) = self.max_abs_f32(args[1], next, &mut max_vis) {
                                    let lb = (1.0 / ma.max(lo).sqrt()) * ROUND_DOWN;
                                    Some(if lb < 1e-35 { 0.0 } else { lb })
                                } else {
                                    Some(0.0)
                                }
                            } else {
                                None
                            }
                        }
                        // Exp (exp2) of non-NaN / finite: >= 0 (or >= 2^lo when bounded below).
                        Some(21) => {
                            if let Some(lo) = self.min_val_f32(args[1], next, visiting) {
                                if lo >= -100.0 {
                                    Some(2.0f64.powf(lo.min(100.0)) * ROUND_DOWN)
                                } else {
                                    Some(0.0)
                                }
                            } else {
                                let mut max_vis = Vec::new();
                                let ma = self.max_abs_f32(args[1], next, &mut max_vis)?;
                                if ma <= 100.0 {
                                    Some(2.0f64.powf(-ma) * ROUND_DOWN)
                                } else {
                                    Some(0.0)
                                }
                            }
                        }
                        // Cos, Sin of finite: always >= -1.0.
                        Some(12 | 13) => {
                            let mut max_vis = Vec::new();
                            self.max_abs_f32(args[1], next, &mut max_vis).map(|_| -1.0)
                        }
                        // Frac of finite: always >= 0.0.
                        Some(22) => {
                            let mut max_vis = Vec::new();
                            self.max_abs_f32(args[1], next, &mut max_vis).map(|_| 0.0)
                        }
                        _ => None,
                    }
                } else if name == "dx.op.binary.f32" && args.len() == 3 {
                    match self.int_value(args[0]) {
                        // FMax (35): DXIL maxNum(NaN, y) == y, so if EITHER arg has a sound
                        // lower bound, the result is never NaN and always >= that bound.
                        Some(35) => {
                            let la = self.min_val_f32(args[1], next, visiting);
                            let lb = self.min_val_f32(args[2], next, visiting);
                            match (la, lb) {
                                (Some(a), Some(b)) => Some(a.max(b)),
                                (Some(a), None) => Some(a),
                                (None, Some(b)) => Some(b),
                                (None, None) => None,
                            }
                        }
                        // FMin (36): both args must have sound lower bounds.
                        Some(36) => {
                            let la = self.min_val_f32(args[1], next, visiting)?;
                            let lb = self.min_val_f32(args[2], next, visiting)?;
                            Some(la.min(lb))
                        }
                        _ => None,
                    }
                } else if is_f32 && self.is_sample_cmp_call(v) {
                    Some(0.0)
                } else {
                    None
                }
            }
            _ => None,
        }
    }

    /// Sound finite `f64` upper bound `hi` on `v` (`v <= hi` for all runtime
    /// bit patterns; `v` is provably NEVER `NaN` and NEVER `+Inf`, though `-Inf`
    /// is permitted).
    pub fn max_val_f32(&self, v: V, depth: u32, visiting: &mut Vec<u32>) -> Option<f64> {
        const MAX_ARITH_BOUND: f64 = 1e35;
        const ROUND_DOWN: f64 = 1.0 - 1e-6;
        const ROUND_UP: f64 = 1.0 + 1e-6;

        if let Some(k) = self.float_k(v) {
            return k.is_finite().then(|| f64::from(k));
        }
        if depth == 0 {
            return None;
        }
        let V::Inst(idx) = v else {
            return None;
        };
        let is_f32 = self.types[self.insts[idx as usize].ty.0 as usize] == TypeDef::Float;
        let next = depth - 1;
        match &self.insts[idx as usize].op {
            Op::Cast(Cast::Bitcast, inner) => {
                if self.types[self.type_of(*inner).0 as usize] == TypeDef::Float {
                    return self.max_val_f32(*inner, next, visiting);
                }
                if let V::Inst(j) = *inner
                    && let Op::Cast(Cast::Bitcast, f) = self.insts[j as usize].op
                    && self.types[self.type_of(f).0 as usize] == TypeDef::Float
                {
                    return self.max_val_f32(f, next, visiting);
                }
                None
            }
            Op::Extract(agg, lane) if is_f32 && *lane < 4 && self.is_sample_cmp_call(*agg) => {
                Some(1.0)
            }
            Op::Select(_, x, y) if is_f32 => {
                let hx = self.max_val_f32(*x, next, visiting)?;
                let hy = self.max_val_f32(*y, next, visiting)?;
                Some(hx.max(hy))
            }
            Op::Phi(inc) if is_f32 => {
                if inc.is_empty() || visiting.contains(&idx) {
                    return None;
                }
                visiting.push(idx);
                let mut best = f64::NEG_INFINITY;
                let mut ok = true;
                for &(val, _) in inc {
                    if let Some(hi) = self.max_val_f32(val, next, visiting) {
                        best = best.max(hi);
                    } else {
                        ok = false;
                        break;
                    }
                }
                visiting.pop();
                (ok && best.is_finite()).then_some(best)
            }
            Op::Bin(Bin::Add, a, b) if is_f32 => {
                let ha = self.max_val_f32(*a, next, visiting)?;
                let hb = self.max_val_f32(*b, next, visiting)?;
                let raw = ha + hb;
                let hi = if raw >= 0.0 {
                    raw * ROUND_UP
                } else {
                    raw * ROUND_DOWN
                };
                (hi.is_finite() && hi <= MAX_ARITH_BOUND).then_some(hi)
            }
            Op::Bin(Bin::Sub, a, b) if is_f32 => {
                if self.float_k(*a).is_some_and(|k| k == 0.0) {
                    let mut min_vis = Vec::new();
                    return self.min_val_f32(*b, next, &mut min_vis).map(|lo| -lo);
                }
                let mut max_vis = Vec::new();
                self.max_abs_f32(v, depth, &mut max_vis)
            }
            Op::Call(f, args) => {
                let name = self.funcs[*f as usize].name.as_str();
                if name == "dx.op.unary.f32" && args.len() == 2 && self.int_value(args[0]) == Some(7)
                {
                    // Saturate: always <= 1.0.
                    Some(1.0)
                } else if name == "dx.op.binary.f32" && args.len() == 3 {
                    match self.int_value(args[0]) {
                        // FMin (36): DXIL minNum(NaN, y) == y, so if EITHER arg has a sound
                        // upper bound, the result is never NaN and always <= that bound.
                        Some(36) => {
                            let ha = self.max_val_f32(args[1], next, visiting);
                            let hb = self.max_val_f32(args[2], next, visiting);
                            match (ha, hb) {
                                (Some(a), Some(b)) => Some(a.min(b)),
                                (Some(a), None) => Some(a),
                                (None, Some(b)) => Some(b),
                                (None, None) => None,
                            }
                        }
                        // FMax (35): both args must have sound upper bounds.
                        Some(35) => {
                            let ha = self.max_val_f32(args[1], next, visiting)?;
                            let hb = self.max_val_f32(args[2], next, visiting)?;
                            Some(ha.max(hb))
                        }
                        _ => None,
                    }
                } else {
                    let mut max_vis = Vec::new();
                    self.max_abs_f32(v, depth, &mut max_vis)
                }
            }
            _ => {
                let mut max_vis = Vec::new();
                self.max_abs_f32(v, depth, &mut max_vis)
            }
        }
    }

    /// Sound `f64` upper bound on `|v|` when `v` is provably a finite `f32`
    /// (never `±Inf` or `NaN`), rejecting cyclic `Phi` nodes via `visiting`.
    pub fn max_abs_f32(&self, v: V, depth: u32, visiting: &mut Vec<u32>) -> Option<f64> {
        /// Safety ceiling well below `f32::MAX` (`~3.4e38`) so combined
        /// arithmetic results cannot overflow to `±Inf` under `f32` rounding.
        const MAX_ARITH_BOUND: f64 = 1e35;
        /// Conservative multiplicative slack per `f32` rounding step (`>> 2^-23`).
        const ROUND_SLACK: f64 = 1.0 + 1e-6;

        if let Some(k) = self.float_k(v) {
            return k.is_finite().then(|| f64::from(k).abs());
        }
        if depth == 0 {
            return None;
        }
        let V::Inst(idx) = v else {
            return None;
        };
        let is_f32 = self.types[self.insts[idx as usize].ty.0 as usize] == TypeDef::Float;
        let next = depth - 1;
        match &self.insts[idx as usize].op {
            Op::Cast(Cast::UiToFp, x) if is_f32 => {
                match self.types[self.type_of(*x).0 as usize] {
                    TypeDef::Int(b) if b <= 32 => {
                        Some(f64::from(self.known_u32_max(*x, 4) as f32))
                    }
                    TypeDef::Int(b) if b <= 64 => Some(u64::MAX as f64),
                    _ => None,
                }
            }
            Op::Cast(Cast::SiToFp, x) if is_f32 => {
                match self.types[self.type_of(*x).0 as usize] {
                    TypeDef::Int(b) if b <= 32 => Some(f64::from(u32::MAX)),
                    TypeDef::Int(b) if b <= 64 => Some(u64::MAX as f64),
                    _ => None,
                }
            }
            Op::Cast(Cast::Bitcast, inner) => {
                if self.types[self.type_of(*inner).0 as usize] == TypeDef::Float {
                    return self.max_abs_f32(*inner, next, visiting);
                }
                if let V::Inst(j) = *inner
                    && let Op::Cast(Cast::Bitcast, f) = self.insts[j as usize].op
                    && self.types[self.type_of(f).0 as usize] == TypeDef::Float
                {
                    return self.max_abs_f32(f, next, visiting);
                }
                None
            }
            Op::Extract(agg, lane) if is_f32 && *lane < 4 && self.is_sample_cmp_call(*agg) => {
                Some(1.0)
            }
            Op::Select(_, x, y) => {
                let mx = self.max_abs_f32(*x, next, visiting)?;
                let my = self.max_abs_f32(*y, next, visiting)?;
                Some(mx.max(my))
            }
            Op::Bin(op @ (Bin::Add | Bin::Sub), a, b) if is_f32 => {
                if *op == Bin::Sub && self.float_k(*a).is_some_and(|k| k == 0.0) {
                    return self.max_abs_f32(*b, next, visiting);
                }
                let ma = self.max_abs_f32(*a, next, visiting)?;
                let mb = self.max_abs_f32(*b, next, visiting)?;
                let bound = (ma + mb) * ROUND_SLACK;
                (bound.is_finite() && bound <= MAX_ARITH_BOUND).then_some(bound)
            }
            Op::Bin(Bin::Mul, a, b) if is_f32 => {
                let ma = self.max_abs_f32(*a, next, visiting)?;
                let mb = self.max_abs_f32(*b, next, visiting)?;
                let bound = (ma * mb) * ROUND_SLACK;
                (bound.is_finite() && bound <= MAX_ARITH_BOUND).then_some(bound)
            }
            Op::Bin(Bin::SDiv, num, den) if is_f32 => {
                // LLVM/DXIL FDiv is encoded as Bin::SDiv on Float types.
                let mn = self.max_abs_f32(*num, next, visiting)?;
                let eps = if let Some(k) = self.float_k(*den)
                    && k.is_finite()
                {
                    f64::from(k).abs()
                } else {
                    let mut min_vis = Vec::new();
                    self.min_val_f32(*den, next, &mut min_vis)?
                };
                if eps >= 1e-30 {
                    let bound = (mn / eps) * ROUND_SLACK;
                    (bound.is_finite() && bound <= MAX_ARITH_BOUND).then_some(bound)
                } else {
                    None
                }
            }
            Op::Phi(inc) if is_f32 => {
                if inc.is_empty() || visiting.contains(&idx) {
                    return None;
                }
                visiting.push(idx);
                let mut best = 0.0f64;
                let mut ok = true;
                for &(val, _) in inc {
                    if let Some(m) = self.max_abs_f32(val, next, visiting) {
                        best = best.max(m);
                    } else {
                        ok = false;
                        break;
                    }
                }
                visiting.pop();
                ok.then_some(best)
            }
            Op::Call(f, args) => {
                let name = self.funcs[*f as usize].name.as_str();
                if name == "dx.op.unary.f32" && args.len() == 2 {
                    match self.int_value(args[0]) {
                        // Saturate clamps NaN -> 0 and ±Inf -> [0, 1].
                        Some(7) => Some(1.0),
                        // FAbs preserves magnitude and finiteness.
                        Some(6) => self.max_abs_f32(args[1], next, visiting),
                        // Cos, Sin, Frac: bounded in [-1, 1] / [0, 1] iff input finite.
                        Some(12 | 13 | 22) => {
                            self.max_abs_f32(args[1], next, visiting).map(|_| 1.0)
                        }
                        // Exp (exp2): finite if upper-bounded <= 116 (exp2(-Inf) == 0).
                        Some(21) => {
                            let mut max_vis = Vec::new();
                            let hi = self.max_val_f32(args[1], next, &mut max_vis)?;
                            if hi <= 116.0 {
                                let bound = 2.0f64.powf(hi.max(-150.0)) * ROUND_SLACK;
                                (bound.is_finite() && bound <= MAX_ARITH_BOUND).then_some(bound)
                            } else {
                                None
                            }
                        }
                        // Log (log2): finite iff 0 < eps <= arg <= ma < +Inf.
                        Some(23) => {
                            let ma = self.max_abs_f32(args[1], next, visiting)?;
                            let mut min_vis = Vec::new();
                            let eps = self.min_val_f32(args[1], next, &mut min_vis)?;
                            if eps >= 1e-30 && ma >= eps {
                                let bound =
                                    eps.log2().abs().max(ma.log2().abs()) * ROUND_SLACK;
                                (bound.is_finite() && bound <= MAX_ARITH_BOUND).then_some(bound)
                            } else {
                                None
                            }
                        }
                        // Sqrt: finite iff 0 <= arg <= ma < +Inf.
                        Some(24) => {
                            let ma = self.max_abs_f32(args[1], next, visiting)?;
                            let mut min_vis = Vec::new();
                            let lo = self.min_val_f32(args[1], next, &mut min_vis)?;
                            if lo >= 0.0 {
                                let bound = ma.sqrt() * ROUND_SLACK;
                                (bound.is_finite() && bound <= MAX_ARITH_BOUND).then_some(bound)
                            } else {
                                None
                            }
                        }
                        // Rsqrt: finite iff arg >= eps >= 1e-30 (rsqrt(+Inf) == +0.0).
                        Some(25) => {
                            let mut min_vis = Vec::new();
                            let eps = self.min_val_f32(args[1], next, &mut min_vis)?;
                            if eps >= 1e-30 {
                                let bound = (1.0 / eps.sqrt()) * ROUND_SLACK;
                                (bound.is_finite() && bound <= MAX_ARITH_BOUND).then_some(bound)
                            } else {
                                None
                            }
                        }
                        // Round_{ne,ni,pi,z}: always finite iff input finite; grows by <= 1.
                        Some(26 | 27 | 28 | 29) => self
                            .max_abs_f32(args[1], next, visiting)
                            .map(|m| (m + 1.0).min(f64::from(f32::MAX))),
                        _ => None,
                    }
                } else if name == "dx.op.binary.f32" && args.len() == 3 {
                    match self.int_value(args[0]) {
                        // FMax: finite if both finite, or one finite and the other has a finite upper bound.
                        Some(35) => {
                            let fa = self.max_abs_f32(args[1], next, visiting);
                            let fb = self.max_abs_f32(args[2], next, visiting);
                            match (fa, fb) {
                                (Some(ma), Some(mb)) => Some(ma.max(mb)),
                                (None, Some(mb)) => self
                                    .fmin_operand_max_abs_f32(args[1], next, visiting)
                                    .or_else(|| {
                                        let mut max_vis = Vec::new();
                                        self.max_val_f32(args[1], next, &mut max_vis)
                                            .map(f64::abs)
                                    })
                                    .map(|ua| mb.max(ua)),
                                (Some(ma), None) => self
                                    .fmin_operand_max_abs_f32(args[2], next, visiting)
                                    .or_else(|| {
                                        let mut max_vis = Vec::new();
                                        self.max_val_f32(args[2], next, &mut max_vis)
                                            .map(f64::abs)
                                    })
                                    .map(|ub| ma.max(ub)),
                                (None, None) => None,
                            }
                        }
                        // FMin: finite if both finite, or one finite and the other has a finite lower bound.
                        Some(36) => {
                            let fa = self.max_abs_f32(args[1], next, visiting);
                            let fb = self.max_abs_f32(args[2], next, visiting);
                            match (fa, fb) {
                                (Some(ma), Some(mb)) => Some(ma.max(mb)),
                                (None, Some(mb)) => self
                                    .fmax_operand_max_abs_f32(args[1], next, visiting)
                                    .or_else(|| {
                                        let mut min_vis = Vec::new();
                                        self.min_val_f32(args[1], next, &mut min_vis)
                                            .map(f64::abs)
                                    })
                                    .map(|la| mb.max(la)),
                                (Some(ma), None) => self
                                    .fmax_operand_max_abs_f32(args[2], next, visiting)
                                    .or_else(|| {
                                        let mut min_vis = Vec::new();
                                        self.min_val_f32(args[2], next, &mut min_vis)
                                            .map(f64::abs)
                                    })
                                    .map(|lb| ma.max(lb)),
                                (None, None) => None,
                            }
                        }
                        _ => None,
                    }
                } else if name == "dx.op.tertiary.f32"
                    && args.len() == 4
                    && self.int_value(args[0]) == Some(46)
                {
                    // FMad(a, b, c) = a * b + c.
                    let ma = self.max_abs_f32(args[1], next, visiting)?;
                    let mb = self.max_abs_f32(args[2], next, visiting)?;
                    let mc = self.max_abs_f32(args[3], next, visiting)?;
                    let bound = (ma * mb + mc) * ROUND_SLACK;
                    (bound.is_finite() && bound <= MAX_ARITH_BOUND).then_some(bound)
                } else if (name == "dx.op.dot2.f32"
                    && args.len() == 5
                    && self.int_value(args[0]) == Some(54))
                    || (name == "dx.op.dot3.f32"
                        && args.len() == 7
                        && self.int_value(args[0]) == Some(55))
                    || (name == "dx.op.dot4.f32"
                        && args.len() == 9
                        && self.int_value(args[0]) == Some(56))
                {
                    let n = (args.len() - 1) / 2;
                    let mut sum = 0.0f64;
                    for k in 0..n {
                        let ma = self.max_abs_f32(args[1 + k], next, visiting)?;
                        let mb = self.max_abs_f32(args[1 + n + k], next, visiting)?;
                        sum += ma * mb;
                    }
                    let bound = sum * ROUND_SLACK;
                    (bound.is_finite() && bound <= MAX_ARITH_BOUND).then_some(bound)
                } else if is_f32 && self.is_sample_cmp_call(v) {
                    Some(1.0)
                } else {
                    None
                }
            }
            _ => None,
        }
    }

    fn fmax_operand_max_abs_f32(
        &self,
        v: V,
        depth: u32,
        visiting: &mut Vec<u32>,
    ) -> Option<f64> {
        if depth == 0 {
            return None;
        }
        let V::Inst(idx) = v else {
            return None;
        };
        if let Op::Call(f, args) = &self.insts[idx as usize].op
            && self.funcs[*f as usize].name == "dx.op.binary.f32"
            && args.len() == 3
            && self.int_value(args[0]) == Some(35)
        {
            return self
                .max_abs_f32(args[1], depth - 1, visiting)
                .or_else(|| self.max_abs_f32(args[2], depth - 1, visiting));
        }
        None
    }

    fn fmin_operand_max_abs_f32(
        &self,
        v: V,
        depth: u32,
        visiting: &mut Vec<u32>,
    ) -> Option<f64> {
        if depth == 0 {
            return None;
        }
        let V::Inst(idx) = v else {
            return None;
        };
        if let Op::Call(f, args) = &self.insts[idx as usize].op
            && self.funcs[*f as usize].name == "dx.op.binary.f32"
            && args.len() == 3
            && self.int_value(args[0]) == Some(36)
        {
            return self
                .max_abs_f32(args[1], depth - 1, visiting)
                .or_else(|| self.max_abs_f32(args[2], depth - 1, visiting));
        }
        None
    }

    /// Whether `v` (an `f32` value) is provably finite (never `±Inf` or `NaN`).
    pub fn is_provably_finite_f32(&self, v: V, depth: u32) -> bool {
        let mut visiting = Vec::new();
        self.max_abs_f32(v, depth, &mut visiting).is_some()
    }

    /// Whether `v` (an `f32` value) is provably non-negative with positive sign bit
    /// (never `-0.0` or negative).
    pub fn is_provably_nonneg_f32(&self, v: V, depth: u32) -> bool {
        if let Some(k) = self.float_k(v) {
            return !k.is_nan() && k.is_sign_positive();
        }
        if depth == 0 {
            return false;
        }
        let V::Inst(idx) = v else {
            return false;
        };
        let next = depth - 1;
        match &self.insts[idx as usize].op {
            Op::Cast(Cast::UiToFp, _) => true,
            Op::Select(_, x, y) => {
                self.is_provably_nonneg_f32(*x, next) && self.is_provably_nonneg_f32(*y, next)
            }
            Op::Call(f, args) => {
                self.funcs[*f as usize].name == "dx.op.unary.f32"
                    && args.len() == 2
                    && self.int_value(args[0]) == Some(6) // FAbs clears sign bit
            }
            _ => false,
        }
    }

    #[cfg(all(test, windows))]
    pub(super) fn typed_buffer_accesses(&self) -> impl Iterator<Item = (&str, [i64; 2], Option<i64>)> {
        self.insts.iter().filter_map(move |inst| {
            let Op::Call(func, args) = &inst.op else { return None };
            let name = self.funcs[*func as usize].name.as_str();
            let store = name.starts_with("dx.op.bufferStore.");
            if !store && !name.starts_with("dx.op.bufferLoad.") {
                return None;
            }
            let V::Inst(handle) = *args.get(1)? else { return None };
            let Op::Call(annotate, props) = &self.insts[handle as usize].op else { return None };
            if self.funcs[*annotate as usize].name != "dx.op.annotateHandle" {
                return None;
            }
            let V::Const(props) = *props.get(2)? else { return None };
            let Const::Aggregate(values) = &self.consts[props as usize].1 else { return None };
            let [kind, format] = values.as_slice() else { return None };
            let props = [self.int_value(V::Const(*kind))?, self.int_value(V::Const(*format))?];
            let mask = if store { self.int_value(*args.last()?) } else { None };
            Some((name, props, mask))
        })
    }

    /// Each `cbufferLoadLegacy` on `handle`, before any clean-up: its constant row, and the
    /// value added to that row if the row is `row + value` (`None` for a constant row).
    #[cfg(test)]
    pub(super) fn cbuffer_rows(&self, handle: V) -> Vec<(i64, Option<V>)> {
        self.insts.iter().filter_map(|inst| {
            let Op::Call(func, args) = &inst.op else { return None };
            if !self.funcs[*func as usize].name.starts_with("dx.op.cbufferLoadLegacy.") || args.get(1) != Some(&handle) {
                return None;
            }
            let row = *args.get(2)?;
            if let Some(r) = self.int_value(row) {
                return Some((r, None));
            }
            let V::Inst(i) = row else { return None };
            let Op::Bin(Bin::Add, a, b) = self.insts[i as usize].op else { return None };
            Some((self.int_value(a)?, Some(b)))
        }).collect()
    }

    /// Gives constant `old` the content of `new` (both stay valid).
    pub fn replace_const(&mut self, old: V, new: V) {
        if let (V::Const(o), V::Const(n)) = (old, new) {
            self.consts[o as usize] = self.consts[n as usize].clone();
        }
    }

    /// Looks up an already-declared `dx.op.<name>` function without allocating
    /// a `String` or parameter `Vec<Ty>` on hit, verifying its stored signature
    /// matches `(ret, [opcode_ty, args...])` so no type-table side effect is
    /// ever bypassed on a mismatch.
    pub(crate) fn existing_dx_op(
        &self,
        name: &str,
        ret: Ty,
        opcode_ty: Ty,
        args: &[V],
    ) -> Option<V> {
        let mut buf = [0u8; 64];
        let id = if 6 + name.len() <= buf.len() {
            buf[..6].copy_from_slice(b"dx.op.");
            buf[6..6 + name.len()].copy_from_slice(name.as_bytes());
            let key = std::str::from_utf8(&buf[..6 + name.len()]).ok()?;
            *self.func_ids.get(key)?
        } else {
            let full = format!("dx.op.{name}");
            *self.func_ids.get(&full)?
        };
        let fty = self.funcs[id as usize].ty;
        let TypeDef::Func(f_ret, ref f_params) = self.types[fty.0 as usize] else {
            return None;
        };
        if f_ret != ret || f_params.len() != 1 + args.len() || f_params[0] != opcode_ty {
            return None;
        }
        for (&p, &a) in f_params[1..].iter().zip(args) {
            if p != self.type_of(a) {
                return None;
            }
        }
        Some(V::Func(id))
    }

    /// A function declaration (or `main` with `body`), found by name.
    pub fn function(&mut self, name: &str, ty: Ty, attr: Option<Attr>, body: bool) -> V {
        if let Some(&i) = self.func_ids.get(name) {
            return V::Func(i);
        }
        let i = self.funcs.len() as u32;
        self.funcs.push(Func {
            name: name.into(),
            ty,
            attr,
            body,
        });
        self.func_ids.insert(name.into(), i);
        V::Func(i)
    }

    /// An external global of type `ty` in address space `space` (DXIL
    /// declares thread-group shared memory this way).
    pub fn global(&mut self, name: &str, ty: Ty, space: u32) -> V {
        let ptr = self.ptr_in(ty, space);
        self.globals.push(Global {
            name: name.into(),
            ty,
            ptr,
            space,
            init: None,
        });
        V::Global(self.globals.len() as u32 - 1)
    }

    /// An internal constant global initialised with the constant `init`.
    pub fn constant_global(&mut self, name: &str, init: V) -> V {
        let V::Const(i) = init else {
            panic!("a global initialised with a non-constant")
        };
        let ty = self.consts[i as usize].0;
        let g = self.global(name, ty, 0);
        if let V::Global(n) = g {
            self.globals[n as usize].init = Some(i);
        }
        g
    }

    pub fn new_block(&mut self) -> usize {
        self.blocks.push(Block::default());
        self.blocks.len() - 1
    }

    pub fn type_of(&self, v: V) -> Ty {
        match v {
            V::Global(i) => self.globals[i as usize].ptr,
            V::Const(i) => self.consts[i as usize].0,
            V::Inst(i) => self.insts[i as usize].ty,
            V::Func(i) => {
                let t = self.funcs[i as usize].ty;
                *self
                    .type_ids
                    .get(&TypeDef::Ptr(t, 0))
                    .map(|t| Ty(*t))
                    .as_ref()
                    .expect("function pointer type")
            }
        }
    }

    fn push(&mut self, block: usize, ty: Ty, op: Op) -> V {
        let i = self.insts.len() as u32;
        self.insts.push(Inst { ty, op, flags: 0 });
        // Terminators are kept apart, so a block can still grow at its end.
        self.blocks[block].body.push(i);
        V::Inst(i)
    }

    pub fn bin(&mut self, block: usize, op: Bin, a: V, b: V) -> V {
        let ty = self.type_of(a);
        self.push(block, ty, Op::Bin(op, a, b))
    }
    pub fn bin_flags(&mut self, block: usize, op: Bin, a: V, b: V, flags: u8) -> V {
        let v = self.bin(block, op, a, b);
        if flags != 0 {
            self.set_flags(v, flags);
        }
        v
    }
    pub fn set_flags(&mut self, v: V, flags: u8) {
        if let V::Inst(i) = v {
            self.insts[i as usize].flags = flags;
        }
    }
    pub fn cast(&mut self, block: usize, op: Cast, v: V, to: Ty) -> V {
        self.push(block, to, Op::Cast(op, v))
    }
    pub fn cmp(&mut self, block: usize, pred: u8, a: V, b: V) -> V {
        let t = self.int(1);
        self.push(block, t, Op::Cmp(pred, a, b))
    }
    pub fn select(&mut self, block: usize, c: V, t: V, f: V) -> V {
        let ty = self.type_of(t);
        self.push(block, ty, Op::Select(c, t, f))
    }
    pub fn extract(&mut self, block: usize, agg: V, index: u32) -> V {
        let ty = match &self.types[self.type_of(agg).0 as usize] {
            TypeDef::Struct(_, f) => f[index as usize],
            TypeDef::Array(_, t) => *t,
            t => panic!("extractvalue from {t:?}"),
        };
        self.push(block, ty, Op::Extract(agg, index))
    }
    pub fn call(&mut self, block: usize, f: V, args: Vec<V>) -> V {
        let V::Func(i) = f else {
            panic!("call of a non-function")
        };
        let TypeDef::Func(ret, _) = self.types[self.funcs[i as usize].ty.0 as usize] else {
            unreachable!()
        };
        self.push(block, ret, Op::Call(i, args))
    }
    /// A phi at the top of `block`; incoming values come with [`Module::set_phi`].
    pub fn phi(&mut self, block: usize, ty: Ty) -> V {
        let i = self.insts.len() as u32;
        self.insts.push(Inst {
            ty,
            op: Op::Phi(Vec::new()),
            flags: 0,
        });
        self.blocks[block].phis.push(i);
        V::Inst(i)
    }
    /// The address of element `index` of the array `ptr` points to.
    pub fn element(&mut self, block: usize, ptr: V, index: V) -> V {
        let TypeDef::Ptr(arr, space) = self.types[self.type_of(ptr).0 as usize] else {
            panic!("element of a non-pointer")
        };
        let TypeDef::Array(_, elem) = self.types[arr.0 as usize] else {
            panic!("element of a non-array")
        };
        let ty = self.ptr_in(elem, space);
        let zero = self.i32(0);
        self.push(block, ty, Op::Gep(arr, ptr, vec![zero, index]))
    }
    pub fn load(&mut self, block: usize, ptr: V) -> V {
        let TypeDef::Ptr(ty, _) = self.types[self.type_of(ptr).0 as usize] else {
            panic!("load from a non-pointer")
        };
        self.push(block, ty, Op::Load(ptr))
    }
    pub fn store(&mut self, block: usize, ptr: V, value: V) {
        let void = self.void();
        self.push(block, void, Op::Store(ptr, value));
    }
    pub fn atomic(&mut self, block: usize, op: Rmw, ptr: V, value: V) -> V {
        let ty = self.type_of(value);
        self.push(block, ty, Op::AtomicRmw(op, ptr, value))
    }
    /// The old value of a compare-exchange.
    pub fn cmpxchg(&mut self, block: usize, ptr: V, expected: V, new: V) -> V {
        let (i32t, i1) = (self.type_of(new), self.int(1));
        let pair = self.ty(TypeDef::Struct(None, vec![i32t, i1]));
        let r = self.push(block, pair, Op::CmpXchg(ptr, expected, new));
        self.extract(block, r, 0)
    }

    pub fn set_phi(&mut self, phi: V, incoming: Vec<(V, usize)>) {
        let V::Inst(i) = phi else { panic!() };
        self.insts[i as usize].op = Op::Phi(incoming);
    }
    pub fn terminate(&mut self, block: usize, t: Term) {
        self.blocks[block].term = Some(t);
    }

    /// How `block` ends, once it does.
    pub fn term(&self, block: usize) -> Option<Term> {
        self.blocks[block].term
    }

    /// Every block that returns branches to one block that returns, as DXC
    /// writes a function. The structurizer of dxil-spirv before November 2026
    /// (in vkd3d-proton before 3.2, so in Proton 11.0) found no merge point
    /// for a loop with one exit that returns and another that goes on to code
    /// also reached from outside the loop, and wrote SPIR-V that leaves the
    /// loop by neither its merge nor its continue; RADV crashed reading it.
    /// Exact: a return takes no value here. Nothing when fewer than two
    /// blocks return. A module has one function with a body (`main`), whose
    /// blocks are all of `blocks`; every other function is a declaration.
    pub fn single_return(&mut self) {
        debug_assert!(
            self.funcs.iter().filter(|f| f.body).count() <= 1,
            "single_return: the blocks of a module belong to its one defined function"
        );
        let returning: Vec<usize> = (0..self.blocks.len())
            .filter(|&b| matches!(self.blocks[b].term, Some(Term::Ret)))
            .collect();
        if returning.len() < 2 {
            return;
        }
        let ret = self.new_block();
        self.blocks[ret].term = Some(Term::Ret);
        for b in returning {
            self.blocks[b].term = Some(Term::Br(ret));
        }
    }

    /// The exits of a finished program: a pixel program's discards moved to
    /// one exit block ([`Self::unify_pixel_discards`], with
    /// `defer_discards`), then every return sent to one block
    /// ([`Self::single_return`], with `single_return`). In that order: the
    /// first acts only while two or more blocks return, which the second
    /// ends. Returns the discard calls moved.
    pub fn join_exits(&mut self, defer_discards: bool, single_return: bool) -> usize {
        let moved = if defer_discards {
            self.unify_pixel_discards()
        } else {
            0
        };
        if single_return {
            self.single_return();
        }
        moved
    }

    pub fn md_str(&mut self, s: &str) -> Md {
        self.mds.push(MdDef::Str(s.into()));
        Md(self.mds.len() as u32 - 1)
    }
    pub fn md_value(&mut self, v: V) -> Md {
        let ty = self.type_of(v);
        self.mds.push(MdDef::Value(ty, v));
        Md(self.mds.len() as u32 - 1)
    }
    pub fn md_node(&mut self, ops: Vec<Option<Md>>) -> Md {
        self.mds.push(MdDef::Node(ops));
        Md(self.mds.len() as u32 - 1)
    }
    pub fn named_md(&mut self, name: &str, nodes: Vec<Md>) {
        self.named.push((name.into(), nodes));
    }

    /// The module as bitcode.
    /// Which instructions are written: every body instruction, the branch
    /// conditions, and whatever they read, transitively (a phi nothing reads
    /// is dropped). A worklist visits each instruction once, so a long chain
    /// of merges costs one pass, not one pass per merge.
    fn live(&self) -> Vec<bool> {
        let mut live = vec![false; self.insts.len()];
        let mut work: Vec<u32> = Vec::new();
        let mark = |live: &mut [bool], work: &mut Vec<u32>, v: V| {
            if let V::Inst(i) = v
                && !live[i as usize]
            {
                live[i as usize] = true;
                work.push(i);
            }
        };
        for b in &self.blocks {
            for &i in &b.body {
                mark(&mut live, &mut work, V::Inst(i));
            }
            if let Some(Term::CondBr(c, ..)) = b.term {
                mark(&mut live, &mut work, c);
            }
        }
        while let Some(i) = work.pop() {
            for_each_operand(&self.insts[i as usize].op, |v| {
                mark(&mut live, &mut work, v)
            });
        }
        live
    }

    /// The blocks block `b` branches to.
    fn successors(&self, b: usize) -> Succs {
        successors(self.blocks[b].term)
    }

    /// `LARP_JOIN_EDGES` (off unless asked for, `super::join_edges`): a block with no phi
    /// and no instruction that only jumps on (the lowering gives every forward edge into a
    /// join a block of its own, for what it computes on that edge, and most stay empty) is
    /// left out: the block before it goes straight on and the target's phis name that block.
    /// A loop whose exits all lead to one join then has one exit block, as DXC's code has, not
    /// one empty block per exit, which the AMD compiler joined behind per-lane flags. Not
    /// where the block before already reaches the target (its two sides would be one block
    /// with two values), nor for the entry. Exact: no instruction moves. A block left out
    /// keeps no way in, so [`Self::write`] (blocks reached from the entry) leaves it out.
    /// Ported from cool_fox 1e316adbe.
    pub fn skip_empty_edges(&mut self) {
        let n = self.blocks.len();
        let reached = {
            let mut seen = vec![false; n];
            let mut stack = Vec::new();
            if n > 0 {
                seen[0] = true;
                stack.push(0usize);
            }
            while let Some(b) = stack.pop() {
                for &s in self.successors(b).iter() {
                    if !seen[s] {
                        seen[s] = true;
                        stack.push(s);
                    }
                }
            }
            seen
        };
        let mut preds: Vec<Vec<usize>> = vec![Vec::new(); n];
        for b in (0..n).filter(|&b| reached[b]) {
            for &s in self.successors(b).iter() {
                preds[s].push(b);
            }
        }
        for t in 1..n {
            if !reached[t] || !self.blocks[t].phis.is_empty() || !self.blocks[t].body.is_empty() {
                continue;
            }
            let Some(Term::Br(target)) = self.blocks[t].term else {
                continue;
            };
            let [p] = preds[t][..] else { continue };
            if target == t || p == t || self.successors(p).contains(&target) {
                continue;
            }
            let to = |x: usize| if x == t { target } else { x };
            self.blocks[p].term = match self.blocks[p].term {
                Some(Term::Br(x)) => Some(Term::Br(to(x))),
                Some(Term::CondBr(c, x, y)) => Some(Term::CondBr(c, to(x), to(y))),
                other => other,
            };
            for &id in &self.blocks[target].phis {
                if let Op::Phi(incoming) = &mut self.insts[id as usize].op {
                    for (_, from) in incoming.iter_mut() {
                        if *from == t {
                            *from = p;
                        }
                    }
                }
            }
            // (no way in: not written)
            preds[t].clear();
            if let Some(k) = preds[target].iter().position(|&q| q == t) {
                preds[target][k] = p;
            }
            self.blocks[t].term = Some(Term::Ret);
        }
    }

    /// Gives every loop one latch ([`Self::split_shared_latches`],
    /// [`Self::unify_latches`]) and changes nothing else: no value is
    /// rerouted or left undefined. dxil-spirv's structurizer (vkd3d-proton
    /// v3.1-83 and later) converts programs with several returns and loops
    /// of several exits as they are, but never finishes on a header with two
    /// back edges. Its legacy structurizer, in older vkd3d-proton builds, got
    /// loops leaving both to a return and to the code after them wrong, and
    /// the NVIDIA Linux driver crashed compiling what it made of them; the
    /// module is not reshaped for those builds.
    pub fn single_latches(&mut self) {
        let analysis = self.analyze();
        let split = self.split_shared_latches(&analysis.0, &analysis.2);
        if split {
            let analysis = self.analyze();
            self.unify_latches(&analysis.0, &analysis.1, &analysis.2);
        } else {
            self.unify_latches(&analysis.0, &analysis.1, &analysis.2);
        }
    }

    /// Moves active pixel-shader discard calls from eligible return blocks
    /// into one exit block. This keeps killed lanes participating in
    /// derivative/quad work until the shader has finished, avoiding an AMD
    /// RDNA 2 driver miscompile triggered by early discard-and-return exits.
    ///
    /// Blocks with observable side effects after a discard are left unchanged.
    /// Returns the number of discard calls moved.
    pub fn unify_pixel_discards(&mut self) -> usize {
        let Some(&discard_fn) = self.func_ids.get("dx.op.discard") else {
            return 0;
        };
        let (rpo, _, _) = self.analyze();
        let returns: Vec<usize> = rpo
            .into_iter()
            .filter(|&block| matches!(self.blocks[block].term, Some(Term::Ret)))
            .collect();
        if returns.len() < 2 {
            return 0;
        }

        struct Deferred {
            block: usize,
            always_true: bool,
            conditions: Vec<V>,
            discards: usize,
        }

        let mut plan = Vec::with_capacity(returns.len());
        let mut moved = 0usize;
        let mut active_moved = 0usize;

        for block in returns {
            let mut saw_active_discard = false;
            let mut blocked = false;
            let mut always_true = false;
            let mut conditions = Vec::new();
            let mut discards = 0usize;
            let mut active_discards = 0usize;

            for &id in &self.blocks[block].body {
                match &self.insts[id as usize].op {
                    Op::Call(function, args) if *function == discard_fn && args.len() >= 2 => {
                        discards += 1;
                        match self.int_value(args[1]) {
                            Some(0) => {}
                            Some(_) => {
                                saw_active_discard = true;
                                active_discards += 1;
                                always_true = true;
                            }
                            None => {
                                saw_active_discard = true;
                                active_discards += 1;
                                if !always_true && !conditions.contains(&args[1]) {
                                    conditions.push(args[1]);
                                }
                            }
                        }
                    }
                    op if saw_active_discard => {
                        let has_effect = match op {
                            Op::Store(..) | Op::AtomicRmw(..) | Op::CmpXchg(..) => true,
                            Op::Call(function, _) => {
                                let function = &self.funcs[*function as usize];
                                let name = function
                                    .name
                                    .strip_prefix("dx.op.")
                                    .unwrap_or(&function.name);
                                let lane_sensitive = name.starts_with("wave")
                                    || name.starts_with("quad")
                                    || name.starts_with("isHelperLane");
                                // Pixel outputs are suppressed by the unified discard at exit.
                                // Wave/quad operations remain blocked even when marked ReadNone:
                                // their result depends on which lanes are live.
                                !name.starts_with("storeOutput")
                                    && (lane_sensitive
                                        || matches!(
                                            opt::effect(function),
                                            opt::Effect::Lanes | opt::Effect::Writes
                                        ))
                            }
                            _ => false,
                        };
                        if has_effect {
                            blocked = true;
                            break;
                        }
                    }
                    _ => {}
                }
            }

            if blocked {
                continue;
            }
            moved += discards;
            active_moved += active_discards;
            plan.push(Deferred {
                block,
                always_true,
                conditions,
                discards,
            });
        }

        if active_moved == 0 || plan.len() < 2 {
            return 0;
        }

        let exit = self.new_block();
        let i1 = self.int(1);
        let killed = self.phi(exit, i1);
        let mut incoming = Vec::with_capacity(plan.len());

        for deferred in plan {
            if deferred.discards > 0 {
                self.blocks[deferred.block].body.retain(|&id| {
                    !matches!(
                        &self.insts[id as usize].op,
                        Op::Call(function, _) if *function == discard_fn
                    )
                });
            }

            let condition = if deferred.always_true {
                self.bool(true)
            } else if deferred.conditions.is_empty() {
                self.bool(false)
            } else {
                let mut combined = deferred.conditions[0];
                for &condition in &deferred.conditions[1..] {
                    combined = self.bin(deferred.block, Bin::Or, combined, condition);
                }
                combined
            };
            incoming.push((condition, deferred.block));
            self.terminate(deferred.block, Term::Br(exit));
        }

        self.set_phi(killed, incoming);
        let opcode = self.i32(82);
        self.call(exit, V::Func(discard_fn), vec![opcode, killed]);
        self.terminate(exit, Term::Ret);
        moved
    }

    /// A block that branches back to two loop headers (the inner loop's,
    /// and the outer's: "continue the outer loop" from inside the inner one)
    /// gets a latch block of its own for the outer loop, so each loop has
    /// one. dxil-spirv's structurizer never finished on a compute program
    /// with such a block. Returns whether any latch was split.
    fn split_shared_latches(&mut self, rpo: &[usize], idom: &[usize]) -> bool {
        let mut changed = false;
        let dominates = |a: usize, mut b: usize| loop {
            if a == b {
                return true;
            }
            if b == 0 || idom[b] == usize::MAX {
                return false;
            }
            b = idom[b];
        };
        for &u in rpo {
            let Some(Term::CondBr(c, t, f)) = self.blocks[u].term else { continue };
            if t == f || !dominates(t, u) || !dominates(f, u) {
                continue;
            }
            // The outer header dominates the inner one.
            let outer_is_t = dominates(t, f);
            let outer = if outer_is_t { t } else { f };
            let latch = self.new_block();
            self.terminate(latch, Term::Br(outer));
            for p in self.blocks[outer].phis.clone() {
                if let Op::Phi(inc) = &mut self.insts[p as usize].op {
                    for x in inc.iter_mut().filter(|x| x.1 == u) {
                        x.1 = latch;
                    }
                }
            }
            self.blocks[u].term = Some(if outer_is_t {
                Term::CondBr(c, latch, f)
            } else {
                Term::CondBr(c, t, latch)
            });
            changed = true;
        }
        changed
    }

    /// A loop header reached by two or more back edges ("continue" from
    /// two places) gets one latch block they all go through, as DXC's loops
    /// have (LLVM's loop-simplify). dxil-spirv's structurizer never finished
    /// on compute programs with such a header (the title's
    /// irradiance cache shading).
    fn unify_latches(&mut self, rpo: &[usize], preds: &[Vec<usize>], idom: &[usize]) {
        let dominates = |a: usize, mut b: usize| loop {
            if a == b {
                return true;
            }
            if b == 0 || idom[b] == usize::MAX {
                return false;
            }
            b = idom[b];
        };
        for &h in rpo {
            let mut back: Vec<usize> = preds[h].iter().copied().filter(|&u| dominates(h, u)).collect();
            back.sort_unstable();
            back.dedup();
            if back.len() < 2 {
                continue;
            }
            let latch = self.new_block();
            self.terminate(latch, Term::Br(h));
            for p in self.blocks[h].phis.clone() {
                let ty = self.insts[p as usize].ty;
                let Op::Phi(incoming) = self.insts[p as usize].op.clone() else { continue };
                let (round, mut kept): (Vec<_>, Vec<_>) = incoming.into_iter().partition(|x| back.contains(&x.1));
                let Some(&(first, _)) = round.first() else { continue };
                let v = if round.iter().all(|x| x.0 == first) {
                    first
                } else {
                    let q = self.phi(latch, ty);
                    self.set_phi(q, round);
                    q
                };
                kept.push((v, latch));
                self.set_phi(V::Inst(p), kept);
            }
            let to = |b: usize| if b == h { latch } else { b };
            for &u in &back {
                self.blocks[u].term = match self.blocks[u].term {
                    Some(Term::Br(t)) => Some(Term::Br(to(t))),
                    Some(Term::CondBr(c, t, f)) => Some(Term::CondBr(c, to(t), to(f))),
                    other => other,
                };
            }
        }
    }

    /// Reverse postorder from the entry, predecessors, immediate dominators
    /// (Cooper, Harvey and Kennedy; `usize::MAX` for unreachable blocks).
    fn analyze(&self) -> (Vec<usize>, Vec<Vec<usize>>, Vec<usize>) {
        let n = self.blocks.len();
        let succs = |b: usize| successors(self.blocks[b].term);
        let mut seen = vec![false; n];
        let mut post = Vec::new();
        let mut stack = vec![(0usize, 0usize)];
        seen[0] = true;
        while let Some(top) = stack.last_mut() {
            let (b, k) = *top;
            top.1 += 1;
            match succs(b).get(k) {
                Some(&s) if !seen[s] => {
                    seen[s] = true;
                    stack.push((s, 0));
                }
                Some(_) => {}
                None => {
                    post.push(b);
                    stack.pop();
                }
            }
        }
        post.reverse();
        let rpo = post;
        let mut order = vec![usize::MAX; n];
        for (i, &b) in rpo.iter().enumerate() {
            order[b] = i;
        }
        let mut preds = vec![Vec::new(); n];
        for &b in &rpo {
            for &s in succs(b).iter() {
                preds[s].push(b);
            }
        }
        let mut idom = vec![usize::MAX; n];
        idom[0] = 0;
        let mut changed = true;
        while changed {
            changed = false;
            for &b in rpo.iter().skip(1) {
                let mut new = usize::MAX;
                for &p in &preds[b] {
                    if idom[p] == usize::MAX {
                        continue;
                    }
                    new = if new == usize::MAX {
                        p
                    } else {
                        let (mut x, mut y) = (p, new);
                        while x != y {
                            while order[x] > order[y] {
                                x = idom[x];
                            }
                            while order[y] > order[x] {
                                y = idom[y];
                            }
                        }
                        x
                    };
                }
                if new != idom[b] {
                    idom[b] = new;
                    changed = true;
                }
            }
        }
        (rpo, preds, idom)
    }

    pub fn write(&self) -> Vec<u8> {
        let est_words = self
            .insts
            .len()
            .saturating_mul(4)
            .saturating_add(self.consts.len().saturating_mul(2))
            .saturating_add(self.mds.len().saturating_mul(4))
            .saturating_add(256);
        let mut w = Writer::with_capacity(est_words);
        // Reusable scratch buffer for variable-length records across all blocks.
        let mut r: Vec<u64> = Vec::with_capacity(16);
        w.bytes(b"BC\xC0\xDE");
        w.enter(MODULE_BLOCK, 3);
        w.record(1, &[1]); // VERSION: relative value ids

        // Attribute groups 1-4 and one list per group.
        w.enter(PARAMATTR_GROUP_BLOCK, 3);
        for (id, kinds) in [
            (1, &[18u64, 20][..]),
            (2, &[18]),
            (3, &[18, 21]),
            (4, &[12, 18]),
        ] {
            r.clear();
            r.extend([id, 0xFFFF_FFFF]);
            for &k in kinds {
                r.extend([0, k]);
            }
            w.record(3, &r);
        }
        w.exit();
        w.enter(PARAMATTR_BLOCK, 3);
        for id in 1..=4 {
            w.record(2, &[id]);
        }
        w.exit();

        w.enter(TYPE_BLOCK, 4);
        w.record(1, &[self.types.len() as u64]);
        for t in &self.types {
            match t {
                TypeDef::Void => w.record(2, &[]),
                TypeDef::Half => w.record(10, &[]),
                TypeDef::Float => w.record(3, &[]),
                TypeDef::Double => w.record(4, &[]),
                TypeDef::Int(b) => w.record(7, &[u64::from(*b)]),
                TypeDef::Ptr(p, space) => w.record(8, &[u64::from(p.0), u64::from(*space)]),
                TypeDef::Array(n, e) => w.record(11, &[u64::from(*n), u64::from(e.0)]),
                TypeDef::Struct(name, fields) => {
                    r.clear();
                    r.push(0);
                    r.extend(fields.iter().map(|f| u64::from(f.0)));
                    match name {
                        Some(n) => {
                            w.record_bytes(19, &[], n.as_bytes());
                            w.record(20, &r);
                        }
                        None => w.record(18, &r),
                    }
                }
                TypeDef::Func(ret, params) => {
                    r.clear();
                    r.extend([0, u64::from(ret.0)]);
                    r.extend(params.iter().map(|p| u64::from(p.0)));
                    w.record(21, &r);
                }
            }
        }
        w.exit();

        w.record_bytes(2, &[], b"dxil-ms-dx");
        w.record_bytes(
            3,
            &[],
            b"e-m:e-p:32:32-i1:32-i8:32-i16:32-i32:32-i64:64-f16:32-f32:32-f64:64-n8:16:32:64",
        );
        let first_const = (self.globals.len() + self.funcs.len()) as u64;
        for g in &self.globals {
            // [type, address space << 2 | explicit type | constant, init id
            // + 1, linkage (external 0, internal 3), log2 alignment + 1,
            // section]
            let (constant, init, linkage) = match g.init {
                Some(i) => (1, first_const + u64::from(i) + 1, 3),
                None => (0, 0, 0),
            };
            w.record(
                7,
                &[
                    u64::from(g.ty.0),
                    u64::from(g.space) << 2 | 2 | constant,
                    init,
                    linkage,
                    3,
                    0,
                ],
            );
        }
        for f in &self.funcs {
            // [type, cc, isproto, linkage, paramattr, align, section,
            // visibility, gc, unnamed_addr, prologue, dllstorage, comdat, prefix]
            let attr = f.attr.map_or(0, |a| a as u64);
            w.record(
                8,
                &[
                    u64::from(f.ty.0),
                    0,
                    u64::from(!f.body),
                    0,
                    attr,
                    0,
                    0,
                    0,
                    0,
                    0,
                    0,
                    0,
                    0,
                    0,
                ],
            );
        }

        // Value ids: globals, functions, constants, instructions.
        let globals = self.globals.len() as u32;
        let funcs = globals + self.funcs.len() as u32;
        let const_id = |i: u32| u64::from(funcs + i);
        w.enter(CONSTANTS_BLOCK, 4);
        let mut current = None;
        for (ty, c) in &self.consts {
            if current != Some(*ty) {
                w.record(1, &[u64::from(ty.0)]);
                current = Some(*ty);
            }
            match c {
                Const::Undef => w.record(3, &[]),
                Const::Int(v) => w.record(4, &[signed(*v)]),
                Const::Half(bits) => w.record(6, &[u64::from(*bits)]),
                Const::Float(bits) => w.record(6, &[u64::from(*bits)]),
                Const::Aggregate(ids) => {
                    r.clear();
                    r.extend(ids.iter().map(|&i| const_id(i)));
                    w.record(7, &r);
                }
            }
        }
        w.exit();

        // Phis nothing reads are left out (one register per phi makes many).
        let live = self.live();

        // Blocks are laid out in reverse postorder, so every block follows
        // its forward predecessors (drivers take a branch to an earlier
        // block for a loop's back edge).
        let succs = |b: usize| successors(self.blocks[b].term);
        let mut seen = vec![false; self.blocks.len()];
        let mut post = Vec::new();
        let mut stack = vec![(0usize, 0usize)];
        seen[0] = true;
        while let Some(top) = stack.last_mut() {
            let (b, k) = *top;
            top.1 += 1;
            match succs(b).get(k) {
                Some(&s) if !seen[s] => {
                    seen[s] = true;
                    stack.push((s, 0));
                }
                Some(_) => {}
                None => {
                    post.push(b);
                    stack.pop();
                }
            }
        }
        post.reverse();
        let mut pos = vec![u64::MAX; self.blocks.len()];
        for (n, &b) in post.iter().enumerate() {
            pos[b] = n as u64;
        }
        // An empty latch (only a branch back to its loop header) is folded
        // into its one predecessor, so the exiting block is the latch as in
        // DXC's loops; the AMD driver hangs on divergent loops otherwise.
        let mut preds = vec![Vec::new(); self.blocks.len()];
        for &b in &post {
            for &s in succs(b).iter() {
                preds[s].push(b);
            }
        }
        let mut fold = vec![None; self.blocks.len()];
        for &b in &post {
            let blk = &self.blocks[b];
            if let (Some(Term::Br(h)), true, [p]) = (
                blk.term,
                blk.phis.is_empty() && blk.body.is_empty(),
                &preds[b][..],
            ) && pos[h] < pos[b]
                && !succs(*p).contains(&h)
                // Not into the latch of another loop: one block would close
                // two loops (see `split_shared_latches`).
                && !succs(*p).iter().any(|&s| s != b && pos[s] <= pos[*p])
            {
                fold[b] = Some((*p, h));
            }
        }
        let layout: Vec<usize> = post.into_iter().filter(|&b| fold[b].is_none()).collect();
        let mut pos = vec![u64::MAX; self.blocks.len()];
        for (n, &b) in layout.iter().enumerate() {
            pos[b] = n as u64;
        }
        // Branch targets and phi blocks through folded latches.
        let target = |t: usize| fold[t].map_or(pos[t], |(_, h)| pos[h]);
        let from = |b: usize| fold[b].map_or(pos[b], |(p, _)| pos[p]);

        // Instruction value ids, in layout order.
        let base = funcs + self.consts.len() as u32;
        let mut ids = vec![u32::MAX; self.insts.len()];
        let mut next = base;
        for b in layout.iter().map(|&b| &self.blocks[b]) {
            for &i in b.phis.iter().filter(|&&i| live[i as usize]).chain(&b.body) {
                if !self.is_void(self.insts[i as usize].ty) {
                    ids[i as usize] = next;
                    next += 1;
                }
            }
        }
        let abs = |v: V| -> u32 {
            match v {
                V::Global(i) => i,
                V::Func(i) => globals + i,
                V::Const(i) => funcs + i,
                V::Inst(i) => {
                    let id = ids[i as usize];
                    assert_ne!(id, u32::MAX, "use of a void value");
                    id
                }
            }
        };

        w.enter(METADATA_BLOCK, 3);
        for m in &self.mds {
            match m {
                MdDef::Str(s) => w.record_bytes(1, &[], s.as_bytes()),
                MdDef::Value(ty, v) => w.record(2, &[u64::from(ty.0), u64::from(abs(*v))]),
                MdDef::Node(ops) => {
                    r.clear();
                    r.extend(ops.iter().map(|o| o.map_or(0, |m| u64::from(m.0) + 1)));
                    w.record(3, &r);
                }
            }
        }
        for (name, nodes) in &self.named {
            w.record_bytes(4, &[], name.as_bytes());
            r.clear();
            r.extend(nodes.iter().map(|m| u64::from(m.0)));
            w.record(10, &r);
        }
        w.exit();
        // The metadata kinds an LLVM 3.7 module declares, as DXC writes them.
        w.enter(METADATA_BLOCK, 3);
        for (id, kind) in [
            "dbg",
            "tbaa",
            "prof",
            "fpmath",
            "range",
            "tbaa.struct",
            "invariant.load",
            "alias.scope",
            "noalias",
            "nontemporal",
            "llvm.mem.parallel_loop_access",
            "nonnull",
            "dereferenceable",
            "dereferenceable_or_null",
        ]
        .into_iter()
        .enumerate()
        {
            w.record_bytes(6, &[id as u64], kind.as_bytes());
        }
        w.exit();

        w.enter(VALUE_SYMTAB_BLOCK, 4);
        let names = self.globals.iter().map(|g| &g.name);
        for (i, name) in names.chain(self.funcs.iter().map(|f| &f.name)).enumerate() {
            w.record_bytes(1, &[i as u64], name.as_bytes());
        }
        w.exit();

        w.enter(FUNCTION_BLOCK, 4);
        w.record(1, &[layout.len() as u64]);
        let mut inst_id = base;
        for b in layout.iter().map(|&b| &self.blocks[b]) {
            for &i in b.phis.iter().filter(|&&i| live[i as usize]).chain(&b.body) {
                let inst = &self.insts[i as usize];
                let rel = |v: V| {
                    let a = abs(v);
                    assert!(a < inst_id, "forward reference outside a phi");
                    u64::from(inst_id - a)
                };
                match &inst.op {
                    Op::Bin(op, a, b) => {
                        if inst.flags != 0
                            && matches!(self.types[inst.ty.0 as usize], TypeDef::Float | TypeDef::Half)
                        {
                            w.record(2, &[rel(*a), rel(*b), *op as u64, u64::from(inst.flags)]);
                        } else {
                            w.record(2, &[rel(*a), rel(*b), *op as u64]);
                        }
                    }
                    Op::Cast(op, v) => w.record(3, &[rel(*v), u64::from(inst.ty.0), *op as u64]),
                    Op::Cmp(p, a, b) => w.record(28, &[rel(*a), rel(*b), u64::from(*p)]),
                    Op::Select(c, t, f) => w.record(29, &[rel(*t), rel(*f), rel(*c)]),
                    Op::Extract(a, idx) => w.record(26, &[rel(*a), u64::from(*idx)]),
                    Op::Call(f, args) => {
                        r.clear();
                        r.extend([0, 1 << 15, u64::from(self.funcs[*f as usize].ty.0)]);
                        r.push(rel(V::Func(*f)));
                        r.extend(args.iter().map(|&a| rel(a)));
                        w.record(34, &r);
                    }
                    Op::Phi(incoming) => {
                        r.clear();
                        r.push(u64::from(inst.ty.0));
                        for &(v, b) in incoming {
                            r.push(signed(i64::from(inst_id) - i64::from(abs(v))));
                            r.push(from(b));
                        }
                        w.record(16, &r);
                    }
                    Op::Gep(ty, p, idx) => {
                        r.clear();
                        r.extend([0, u64::from(ty.0), rel(*p)]);
                        r.extend(idx.iter().map(|&i| rel(i)));
                        w.record(43, &r);
                    }
                    // Alignment 4 (log2 + 1), not volatile.
                    Op::Load(p) => w.record(20, &[rel(*p), u64::from(inst.ty.0), 3, 0]),
                    Op::Store(p, v) => w.record(44, &[rel(*p), rel(*v), 3, 0]),
                    // Sequentially consistent, across threads.
                    Op::AtomicRmw(op, p, v) => {
                        w.record(38, &[rel(*p), rel(*v), *op as u64, 0, 6, 1])
                    }
                    Op::CmpXchg(p, c, n) => {
                        w.record(46, &[rel(*p), rel(*c), rel(*n), 0, 6, 1, 6, 0]);
                    }
                }
                if !self.is_void(inst.ty) {
                    inst_id += 1;
                }
            }
            match b.term.expect("unterminated block") {
                Term::Ret => w.record(10, &[]),
                Term::Br(t) => w.record(11, &[target(t)]),
                Term::CondBr(c, t, f) => {
                    let a = abs(c);
                    assert!(a < inst_id);
                    w.record(11, &[target(t), target(f), u64::from(inst_id - a)]);
                }
            }
        }
        w.exit();
        w.exit();
        w.finish()
    }
}

const MODULE_BLOCK: u64 = 8;
const PARAMATTR_BLOCK: u64 = 9;
const PARAMATTR_GROUP_BLOCK: u64 = 10;
const CONSTANTS_BLOCK: u64 = 11;
const FUNCTION_BLOCK: u64 = 12;
const VALUE_SYMTAB_BLOCK: u64 = 14;
const METADATA_BLOCK: u64 = 15;
const TYPE_BLOCK: u64 = 17;

/// Calls `f` with every value `op` reads, in operand order.
fn for_each_operand(op: &Op, mut f: impl FnMut(V)) {
    match op {
        Op::Bin(_, a, b) | Op::Cmp(_, a, b) | Op::Store(a, b) | Op::AtomicRmw(_, a, b) => {
            f(*a);
            f(*b);
        }
        Op::Cast(_, v) | Op::Extract(v, _) | Op::Load(v) => f(*v),
        Op::Select(a, b, c) | Op::CmpXchg(a, b, c) => {
            f(*a);
            f(*b);
            f(*c);
        }
        Op::Call(_, args) => args.iter().copied().for_each(f),
        Op::Phi(inc) => inc.iter().for_each(|x| f(x.0)),
        Op::Gep(_, p, idx) => {
            f(*p);
            idx.iter().copied().for_each(f);
        }
    }
}

fn map_operands(op: &mut Op, mut f: impl FnMut(&mut V)) {
    match op {
        Op::Bin(_, a, b) | Op::Cmp(_, a, b) | Op::Store(a, b) | Op::AtomicRmw(_, a, b) => {
            f(a);
            f(b);
        }
        Op::Cast(_, v) | Op::Extract(v, _) | Op::Load(v) => f(v),
        Op::Select(a, b, c) | Op::CmpXchg(a, b, c) => {
            f(a);
            f(b);
            f(c);
        }
        Op::Call(_, args) => args.iter_mut().for_each(f),
        Op::Phi(inc) => inc.iter_mut().for_each(|x| f(&mut x.0)),
        Op::Gep(_, p, idx) => {
            f(p);
            idx.iter_mut().for_each(f);
        }
    }
}

/// A block's successors (at most two), without allocating.
struct Succs {
    to: [usize; 2],
    len: usize,
}

impl std::ops::Deref for Succs {
    type Target = [usize];
    fn deref(&self) -> &[usize] {
        &self.to[..self.len]
    }
}

fn successors(term: Option<Term>) -> Succs {
    match term {
        Some(Term::Br(t)) => Succs { to: [t, 0], len: 1 },
        Some(Term::CondBr(_, t, f)) => Succs { to: [t, f], len: 2 },
        _ => Succs { to: [0, 0], len: 0 },
    }
}

/// LLVM's signed VBR operand: magnitude shifted left, sign in bit 0.
fn signed(v: i64) -> u64 {
    if v >= 0 {
        (v as u64) << 1
    } else {
        (v.unsigned_abs() << 1) | 1
    }
}

/// The bitstream: little-endian 32-bit words filled from bit 0.
#[derive(Default)]
struct Writer {
    words: Vec<u32>,
    cur: u64,
    bits: u32,
    /// Per open block: abbreviation width, index of its length word.
    stack: Vec<(u32, usize)>,
}

impl Writer {
    fn with_capacity(words: usize) -> Self {
        Self {
            words: Vec::with_capacity(words),
            cur: 0,
            bits: 0,
            stack: Vec::with_capacity(4),
        }
    }

    #[inline]
    fn width(&self) -> u32 {
        self.stack.last().map_or(2, |b| b.0)
    }

    #[inline]
    fn emit(&mut self, v: u64, width: u32) {
        debug_assert!(width <= 32 && (width == 64 || v >> width == 0));
        self.cur |= v << self.bits;
        self.bits += width;
        if self.bits >= 32 {
            self.words.push(self.cur as u32);
            self.cur >>= 32;
            self.bits -= 32;
        }
    }

    #[inline]
    fn vbr(&mut self, mut v: u64, width: u32) {
        let hi = 1u64 << (width - 1);
        if v < hi {
            self.emit(v, width);
            return;
        }
        while v >= hi {
            self.emit((v & (hi - 1)) | hi, width);
            v >>= width - 1;
        }
        self.emit(v, width);
    }

    fn align(&mut self) {
        if self.bits > 0 {
            self.words.push(self.cur as u32);
            self.cur = 0;
            self.bits = 0;
        }
    }

    fn bytes(&mut self, b: &[u8]) {
        for &x in b {
            self.emit(u64::from(x), 8);
        }
    }

    fn enter(&mut self, id: u64, width: u32) {
        self.emit(1, self.width()); // ENTER_SUBBLOCK
        self.vbr(id, 8);
        self.vbr(u64::from(width), 4);
        self.align();
        self.words.push(0);
        self.stack.push((width, self.words.len()));
    }

    fn exit(&mut self) {
        self.emit(0, self.width()); // END_BLOCK
        self.align();
        let (_, start) = self.stack.pop().expect("open block");
        self.words[start - 1] = (self.words.len() - start) as u32;
    }

    /// An unabbreviated record.
    fn record(&mut self, code: u64, ops: &[u64]) {
        self.emit(3, self.width());
        self.vbr(code, 6);
        self.vbr(ops.len() as u64, 6);
        for &o in ops {
            self.vbr(o, 6);
        }
    }

    /// An unabbreviated record with `prefix` operands followed by raw bytes
    /// encoded as VBR6 operands (bit-exact with `chars()` without allocating).
    fn record_bytes(&mut self, code: u64, prefix: &[u64], bytes: &[u8]) {
        self.emit(3, self.width());
        self.vbr(code, 6);
        self.vbr((prefix.len() + bytes.len()) as u64, 6);
        for &o in prefix {
            self.vbr(o, 6);
        }
        for &b in bytes {
            self.vbr(u64::from(b), 6);
        }
    }

    fn finish(mut self) -> Vec<u8> {
        self.align();
        let mut out = Vec::with_capacity(self.words.len() * 4);
        for &w in &self.words {
            out.extend_from_slice(&w.to_le_bytes());
        }
        out
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn writer_record_bytes_and_finish_match_reference() {
        let payloads: &[(&[u64], &[u8])] = &[
            (&[], b""),
            (&[], b"dxil-ms-dx"),
            (&[0], b"dbg"),
            (&[42, 999], b"dx.op.rawBufferLoad.i32"),
            (
                &[],
                b"e-m:e-p:32:32-i1:32-i8:32-i16:32-i32:32-i64:64-f16:32-f32:32-f64:64-n8:16:32:64",
            ),
        ];
        for &(prefix, bytes) in payloads {
            let mut w_new = Writer::with_capacity(16);
            w_new.enter(MODULE_BLOCK, 3);
            w_new.record_bytes(6, prefix, bytes);
            w_new.exit();
            let got = w_new.finish();

            let mut w_ref = Writer::default();
            w_ref.enter(MODULE_BLOCK, 3);
            let mut ops = prefix.to_vec();
            ops.extend(bytes.iter().map(|&b| u64::from(b)));
            w_ref.record(6, &ops);
            w_ref.exit();
            w_ref.align();
            let expected: Vec<u8> = w_ref.words.iter().flat_map(|w| w.to_le_bytes()).collect();
            assert_eq!(got, expected);
        }
    }

    #[test]
    fn single_return_sends_every_return_to_one_block() {
        let mut m = Module::default();
        let entry = m.new_block();
        let left = m.new_block();
        let right = m.new_block();
        let c = m.bool(true);
        m.terminate(entry, Term::CondBr(c, left, right));
        m.terminate(left, Term::Ret);
        m.terminate(right, Term::Ret);
        m.single_return();
        assert_eq!(m.blocks.len(), 4);
        assert!(matches!(m.term(3), Some(Term::Ret)));
        assert!(matches!(m.term(left), Some(Term::Br(3))));
        assert!(matches!(m.term(right), Some(Term::Br(3))));
        assert!(matches!(m.term(entry), Some(Term::CondBr(_, l, r)) if l == left && r == right));
        // One return: nothing changes.
        m.single_return();
        assert_eq!(m.blocks.len(), 4);
    }

    #[test]
    fn primitive_type_cache_preserves_insertion_order_and_single_latches() {
        let mut m = Module::default();
        let f = m.float();
        let i32t = m.int(32);
        let i1t = m.int(1);
        let i8t = m.int(8);
        let void = m.void();
        assert_eq!(m.types, vec![TypeDef::Float, TypeDef::Int(32), TypeDef::Int(1), TypeDef::Int(8), TypeDef::Void]);
        assert_eq!(m.float(), f);
        assert_eq!(m.int(32), i32t);
        assert_eq!(m.int(1), i1t);
        assert_eq!(m.int(8), i8t);
        assert_eq!(m.void(), void);

        // Nested loop with shared latch (triggers split_shared_latches + unify_latches).
        let fty = m.func_ty(void, vec![]);
        m.ptr(fty);
        let _main = m.function("main", fty, None, true);
        let entry = m.new_block();
        let outer = m.new_block();
        let inner = m.new_block();
        let latch = m.new_block();
        let exit = m.new_block();
        let zero = m.i32(0);
        let one = m.i32(1);
        let p_outer = m.phi(outer, i32t);
        let p_inner = m.phi(inner, i32t);
        let next = m.bin(latch, Bin::Add, p_inner, one);
        let c1 = m.cmp(latch, pred::IULT, next, one);
        let c2 = m.cmp(outer, pred::EQ, p_outer, zero);
        m.terminate(entry, Term::Br(outer));
        m.terminate(outer, Term::CondBr(c2, inner, exit));
        m.terminate(inner, Term::Br(latch));
        m.terminate(latch, Term::CondBr(c1, inner, outer));
        m.terminate(exit, Term::Ret);
        m.set_phi(p_outer, vec![(zero, entry), (next, latch)]);
        m.set_phi(p_inner, vec![(p_outer, outer), (next, latch)]);

        m.single_latches();
        let bytes = m.write();
        assert!(bytes.starts_with(b"BC\xC0\xDE"));
    }
}

#[cfg(test)]
mod edge_block_tests {
    use super::*;

    #[test]
    fn empty_edge_blocks_are_left_out() {
        let mut m = Module::default();
        let i32t = m.int(32);
        let void = m.void();
        let fty = m.func_ty(i32t, vec![i32t, i32t]);
        let f = m.function("dx.op.synthetic", fty, Some(Attr::ReadNone), false);
        let main_ty = m.func_ty(void, vec![]);
        m.function("main", main_ty, None, true);
        let (b0, e1, b2, e2, j, e3, k) = (
            m.new_block(),
            m.new_block(),
            m.new_block(),
            m.new_block(),
            m.new_block(),
            m.new_block(),
            m.new_block(),
        );
        let (zero, one) = (m.i32(0), m.i32(1));
        let c = m.cmp(b0, pred::EQ, zero, one);
        m.terminate(b0, Term::CondBr(c, e1, b2));
        m.terminate(e1, Term::Br(j));
        let x = m.call(b2, f, vec![zero, one]);
        m.terminate(b2, Term::Br(e2));
        m.terminate(e2, Term::Br(j));
        let p = m.phi(j, i32t);
        m.set_phi(p, vec![(zero, e1), (x, e2)]);
        // j also reaches k directly: its edge block on the other side stays
        m.terminate(j, Term::CondBr(c, e3, k));
        m.terminate(e3, Term::Br(k));
        let q = m.phi(k, i32t);
        m.set_phi(q, vec![(p, e3), (one, j)]);
        let _ = m.call(k, f, vec![q, p]);
        m.terminate(k, Term::Ret);
        m.skip_empty_edges();
        assert!(matches!(m.blocks[b0].term, Some(Term::CondBr(_, t, f)) if t == j && f == b2));
        assert!(matches!(m.blocks[b2].term, Some(Term::Br(t)) if t == j));
        let V::Inst(pi) = p else { unreachable!() };
        let Op::Phi(inc) = &m.insts[pi as usize].op else { panic!() };
        assert_eq!(inc.iter().map(|&(_, b)| b).collect::<Vec<_>>(), [b0, b2]);
        assert!(matches!(m.blocks[j].term, Some(Term::CondBr(_, t, f)) if t == e3 && f == k));
        assert!(matches!(m.blocks[e3].term, Some(Term::Br(t)) if t == k));
        let _ = m.write();
    }
}

#[cfg(test)]
mod pixel_discard_tests {
    use super::*;

    fn module_with_discard() -> (Module, V) {
        let mut module = Module::default();
        let void = module.void();
        let main_ty = module.func_ty(void, vec![]);
        let _ = module.ptr(main_ty);
        module.function("main", main_ty, None, true);

        let i32_ty = module.int(32);
        let i1_ty = module.int(1);
        let discard_ty = module.func_ty(void, vec![i32_ty, i1_ty]);
        let _ = module.ptr(discard_ty);
        let discard = module.function("dx.op.discard", discard_ty, Some(Attr::NoUnwind), false);
        (module, discard)
    }

    fn declare_void_fn(module: &mut Module, name: &str) -> V {
        let void = module.void();
        let ty = module.func_ty(void, vec![]);
        let _ = module.ptr(ty);
        module.function(name, ty, Some(Attr::NoUnwind), false)
    }

    fn reachable_returns(module: &Module) -> Vec<usize> {
        let (rpo, _, _) = module.analyze();
        rpo.into_iter()
            .filter(|&block| matches!(module.blocks[block].term, Some(Term::Ret)))
            .collect()
    }

    #[test]
    fn merges_multiple_returns_and_or_combines_discard_conditions() {
        let (mut module, discard) = module_with_discard();
        let store_output = declare_void_fn(&mut module, "dx.op.storeOutput.f32");
        let entry = module.new_block();
        let early = module.new_block();
        let middle = module.new_block();
        let normal = module.new_block();
        let opcode = module.i32(82);
        let zero = module.i32(0);
        let one = module.i32(1);
        let first = module.cmp(entry, pred::EQ, zero, one);
        let second = module.cmp(entry, pred::NE, zero, one);
        module.terminate(entry, Term::CondBr(first, early, middle));

        let always = module.bool(true);
        module.call(early, discard, vec![opcode, first]);
        module.call(early, discard, vec![opcode, always]);
        module.terminate(early, Term::Ret);

        let conditional = module.new_block();
        module.terminate(middle, Term::CondBr(second, conditional, normal));
        module.call(conditional, discard, vec![opcode, first]);
        module.call(conditional, discard, vec![opcode, first]);
        module.call(conditional, discard, vec![opcode, second]);
        module.call(conditional, store_output, vec![]);
        module.terminate(conditional, Term::Ret);
        let never = module.bool(false);
        module.call(normal, discard, vec![opcode, never]);
        module.call(normal, store_output, vec![]);
        module.terminate(normal, Term::Ret);

        assert_eq!(module.unify_pixel_discards(), 6);
        assert_eq!(module.blocks[normal].body.len(), 1);
        let returns = reachable_returns(&module);
        assert_eq!(returns.len(), 1);
        let exit = returns[0];
        assert_eq!(module.blocks[exit].phis.len(), 1);
        let phi = module.blocks[exit].phis[0];
        let Op::Phi(incoming) = &module.insts[phi as usize].op else {
            panic!("expected unified discard phi");
        };
        assert_eq!(incoming.len(), 3);
        let early_condition = incoming
            .iter()
            .find(|&&(_, block)| block == early)
            .unwrap()
            .0;
        assert_eq!(module.int_value(early_condition), Some(-1));
        let normal_condition = incoming
            .iter()
            .find(|&&(_, block)| block == normal)
            .unwrap()
            .0;
        assert_eq!(module.int_value(normal_condition), Some(0));
        let combined = incoming
            .iter()
            .find(|&&(_, block)| block == conditional)
            .unwrap()
            .0;
        let V::Inst(or_id) = combined else {
            panic!("expected combined OR condition");
        };
        assert!(matches!(
            module.insts[or_id as usize].op,
            Op::Bin(Bin::Or, left, right) if left == first && right == second
        ));
        assert_eq!(module.blocks[exit].body.len(), 1);
        assert!(!module.write().is_empty());
    }

    /// Two returning blocks, the first discarding: (module, that block).
    fn two_returns_one_discarding() -> (Module, usize) {
        let (mut module, discard) = module_with_discard();
        let entry = module.new_block();
        let early = module.new_block();
        let late = module.new_block();
        let opcode = module.i32(82);
        let zero = module.i32(0);
        let condition = module.cmp(entry, pred::EQ, zero, zero);
        module.terminate(entry, Term::CondBr(condition, early, late));
        module.call(early, discard, vec![opcode, condition]);
        module.terminate(early, Term::Ret);
        module.terminate(late, Term::Ret);
        (module, early)
    }

    #[test]
    fn discards_are_deferred_where_every_return_is_joined_too() {
        let (mut module, early) = two_returns_one_discarding();
        assert_eq!(module.join_exits(true, true), 1);
        assert!(module.blocks[early].body.is_empty());
        assert_eq!(reachable_returns(&module).len(), 1);
        // Control: without the discards' pass only the returns are joined.
        let (mut plain, early) = two_returns_one_discarding();
        assert_eq!(plain.join_exits(false, true), 0);
        assert_eq!(plain.blocks[early].body.len(), 1);
        assert_eq!(reachable_returns(&plain).len(), 1);
    }

    #[test]
    fn one_return_is_left_unchanged() {
        let (mut module, discard) = module_with_discard();
        let block = module.new_block();
        let opcode = module.i32(82);
        let always = module.bool(true);
        module.call(block, discard, vec![opcode, always]);
        module.terminate(block, Term::Ret);

        assert_eq!(module.unify_pixel_discards(), 0);
        assert_eq!(module.blocks.len(), 1);
        assert_eq!(module.blocks[block].body.len(), 1);
    }

    #[test]
    fn entry_only_discard_is_left_unchanged() {
        let (mut module, discard) = module_with_discard();
        let entry = module.new_block();
        let first_return = module.new_block();
        let second_return = module.new_block();
        let opcode = module.i32(82);
        let zero = module.i32(0);
        let condition = module.cmp(entry, pred::EQ, zero, zero);
        module.call(entry, discard, vec![opcode, condition]);
        module.terminate(entry, Term::CondBr(condition, first_return, second_return));
        module.terminate(first_return, Term::Ret);
        module.terminate(second_return, Term::Ret);

        assert_eq!(module.unify_pixel_discards(), 0);
        assert_eq!(module.blocks.len(), 3);
        assert_eq!(reachable_returns(&module).len(), 2);
    }

    #[test]
    fn blocks_with_memory_or_wave_effects_after_discard_are_not_rewritten() {
        let (mut module, discard) = module_with_discard();
        let buffer_store = declare_void_fn(&mut module, "dx.op.rawBufferStore.i32");
        let void = module.void();
        let wave_ty = module.func_ty(void, vec![]);
        let _ = module.ptr(wave_ty);
        let wave_op = module.function(
            "dx.op.waveActiveBallot",
            wave_ty,
            Some(Attr::ReadNone),
            false,
        );
        let entry = module.new_block();
        let buffer = module.new_block();
        let middle = module.new_block();
        let wave = module.new_block();
        let middle2 = module.new_block();
        let clean = module.new_block();
        let normal = module.new_block();
        let opcode = module.i32(82);
        let always = module.bool(true);
        let zero = module.i32(0);
        let condition = module.cmp(entry, pred::EQ, zero, zero);

        module.terminate(entry, Term::CondBr(condition, buffer, middle));
        module.call(buffer, discard, vec![opcode, always]);
        module.call(buffer, buffer_store, vec![]);
        module.terminate(buffer, Term::Ret);

        module.terminate(middle, Term::CondBr(condition, wave, middle2));
        module.call(wave, discard, vec![opcode, always]);
        module.call(wave, wave_op, vec![]);
        module.terminate(wave, Term::Ret);

        module.terminate(middle2, Term::CondBr(condition, clean, normal));
        module.call(clean, discard, vec![opcode, always]);
        module.terminate(clean, Term::Ret);
        module.terminate(normal, Term::Ret);

        assert_eq!(module.unify_pixel_discards(), 1);
        assert!(matches!(module.blocks[buffer].term, Some(Term::Ret)));
        assert_eq!(module.blocks[buffer].body.len(), 2);
        assert!(matches!(module.blocks[wave].term, Some(Term::Ret)));
        assert_eq!(module.blocks[wave].body.len(), 2);
        assert!(matches!(module.blocks[clean].term, Some(Term::Br(_))));
        assert!(matches!(module.blocks[normal].term, Some(Term::Br(_))));
        assert_eq!(reachable_returns(&module).len(), 3);
        assert!(!module.write().is_empty());
    }
}

#[cfg(test)]
impl Module {
    /// The instructions of the blocks reached from the entry, one per line,
    /// with results numbered in order and constants and functions written
    /// out: two modules that compute the same thing the same way list the
    /// same, whatever constants or dead code each made on the way.
    pub(crate) fn listing(&self) -> String {
        use std::fmt::Write;
        let reached = self.reached();
        let mut num = FxHashMap::default();
        let mut out = String::new();
        for (b, block) in self.blocks.iter().enumerate() {
            if !reached[b] {
                continue;
            }
            let _ = writeln!(out, "block {b}:");
            for &i in block.phis.iter().chain(&block.body) {
                let n = num.len();
                num.insert(i, n);
                let op = self.rename(&format!("{:?}", self.insts[i as usize].op), &num);
                let _ = writeln!(out, "  %{n} = {op}");
            }
            let _ = writeln!(out, "  {}", self.rename(&format!("{:?}", block.term), &num));
        }
        out
    }

    /// Constant `id` written out, an aggregate's elements included.
    fn const_text(&self, id: u32) -> String {
        match &self.consts[id as usize].1 {
            Const::Aggregate(all) => {
                let all: Vec<String> = all.iter().map(|&e| self.const_text(e)).collect();
                format!("{{{}}}", all.join(", "))
            }
            k => format!("{k:?}"),
        }
    }

    /// `text` (an operation's `Debug`) with its values named as [`Self::listing`] names them.
    fn rename(&self, text: &str, num: &FxHashMap<u32, usize>) -> String {
        let mut out = String::new();
        let mut rest = text;
        while let Some((at, key)) = ["Inst(", "Const(", "Func(", "Global("]
            .iter()
            .filter_map(|&k| rest.find(k).map(|at| (at, k)))
            .min()
        {
            let end = at + key.len() + rest[at + key.len()..].find(')').expect("a closing parenthesis");
            out.push_str(&rest[..at]);
            let id: u32 = rest[at + key.len()..end].parse().expect("an index");
            match key {
                "Inst(" => match num.get(&id) {
                    Some(n) => write_into(&mut out, format_args!("%{n}")),
                    None => write_into(&mut out, format_args!("%later{id}")),
                },
                "Const(" => out.push_str(&self.const_text(id)),
                "Func(" => out.push_str(&self.funcs[id as usize].name),
                _ => out.push_str(&self.globals[id as usize].name),
            }
            rest = &rest[end + 1..];
        }
        out.push_str(rest);
        out
    }
}

#[cfg(test)]
fn write_into(out: &mut String, args: std::fmt::Arguments) {
    use std::fmt::Write;
    let _ = out.write_fmt(args);
}
