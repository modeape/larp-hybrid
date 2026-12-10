//! A small writer of AS3 bytecode (ABC, as a `DoABC` tag of a UI movie
//! carries it): enough to define classes with slots, methods and
//! constructors, whose code the caller assembles with [`Code`].
//!
//! Every name is a QName in a package namespace; methods take untyped
//! parameters and return untyped values. Scope depths follow the way the
//! title's own movies have their classes compiled: a class whose ancestry
//! (outermost first, its own base last) is `k` classes long has its class
//! initialiser start at depth `k + 2` and its constructor and methods at
//! `k + 3`, each pushing one scope; the script that defines it starts at 1
//! and pushes the global object and each ancestor.

/// An ABC variable-length unsigned integer.
pub fn put_u30(out: &mut Vec<u8>, mut value: u32) {
    loop {
        let byte = (value & 0x7F) as u8;
        value >>= 7;
        if value == 0 {
            out.push(byte);
            return;
        }
        out.push(byte | 0x80);
    }
}

/// A method body's instructions.
#[derive(Default)]
pub struct Code(pub Vec<u8>);

/// The instructions [`Code`] writes, by their AVM2 opcode.
impl Code {
    #[must_use]
    pub fn new() -> Self {
        Self::default()
    }

    fn op(mut self, opcode: u8) -> Self {
        self.0.push(opcode);
        self
    }

    fn op_u30(mut self, opcode: u8, value: u32) -> Self {
        self.0.push(opcode);
        put_u30(&mut self.0, value);
        self
    }

    fn op_u30_u30(mut self, opcode: u8, first: u32, second: u32) -> Self {
        self.0.push(opcode);
        put_u30(&mut self.0, first);
        put_u30(&mut self.0, second);
        self
    }

    #[must_use]
    pub fn getlocal(self, index: u8) -> Self {
        match index {
            0..=3 => self.op(0xD0 + index),
            _ => self.op_u30(0x62, u32::from(index)),
        }
    }
    #[must_use]
    pub fn setlocal(self, index: u8) -> Self {
        match index {
            0..=3 => self.op(0xD4 + index),
            _ => self.op_u30(0x63, u32::from(index)),
        }
    }
    #[must_use]
    pub fn pushscope(self) -> Self {
        self.op(0x30)
    }
    #[must_use]
    pub fn popscope(self) -> Self {
        self.op(0x1D)
    }
    #[must_use]
    pub fn pushnull(self) -> Self {
        self.op(0x20)
    }
    #[must_use]
    pub fn pushtrue(self) -> Self {
        self.op(0x26)
    }
    #[must_use]
    pub fn pushfalse(self) -> Self {
        self.op(0x27)
    }
    #[must_use]
    pub fn pushbyte(mut self, value: u8) -> Self {
        self.0.extend([0x24, value]);
        self
    }
    /// `string` is a string pool index ([`Abc::string`]).
    #[must_use]
    pub fn pushstring(self, string: u32) -> Self {
        self.op_u30(0x2C, string)
    }
    #[must_use]
    pub fn not(self) -> Self {
        self.op(0x96)
    }
    #[must_use]
    pub fn bitand(self) -> Self {
        self.op(0xA8)
    }
    #[must_use]
    pub fn convert_b(self) -> Self {
        self.op(0x76)
    }
    #[must_use]
    pub fn strictequals(self) -> Self {
        self.op(0xAC)
    }
    #[must_use]
    pub fn returnvoid(self) -> Self {
        self.op(0x47)
    }
    #[must_use]
    pub fn constructsuper(self, arguments: u32) -> Self {
        self.op_u30(0x49, arguments)
    }
    #[must_use]
    pub fn construct(self, arguments: u32) -> Self {
        self.op_u30(0x42, arguments)
    }
    /// The multinames are pool indices ([`Abc::qname`]) from here on.
    #[must_use]
    pub fn getlex(self, name: u32) -> Self {
        self.op_u30(0x60, name)
    }
    #[must_use]
    pub fn findpropstrict(self, name: u32) -> Self {
        self.op_u30(0x5D, name)
    }
    #[must_use]
    pub fn getproperty(self, name: u32) -> Self {
        self.op_u30(0x66, name)
    }
    #[must_use]
    pub fn setproperty(self, name: u32) -> Self {
        self.op_u30(0x61, name)
    }
    #[must_use]
    pub fn initproperty(self, name: u32) -> Self {
        self.op_u30(0x68, name)
    }
    #[must_use]
    pub fn callproperty(self, name: u32, arguments: u32) -> Self {
        self.op_u30_u30(0x46, name, arguments)
    }
    #[must_use]
    pub fn callpropvoid(self, name: u32, arguments: u32) -> Self {
        self.op_u30_u30(0x4F, name, arguments)
    }
    #[must_use]
    pub fn newclass(self, class: u32) -> Self {
        self.op_u30(0x58, class)
    }
}

/// A method and its body.
struct Method {
    parameters: u32,
    max_stack: u32,
    locals: u32,
    init_scope: u32,
    code: Vec<u8>,
}

/// A class: its name, its base, its ancestry for the scope chain, its
/// constructor, its instance slots and methods, by multiname and method.
struct Class {
    name: u32,
    base: u32,
    ancestry: Vec<u32>,
    constructor: u32,
    class_init: u32,
    slots: Vec<u32>,
    methods: Vec<(u32, u32)>,
}

/// A constructor or method for [`Abc::class`]: how many parameters it
/// takes, the most values it stacks, how many locals it uses (`this`, the
/// parameters and any more), and its code.
pub struct Body {
    pub parameters: u32,
    pub max_stack: u32,
    pub locals: u32,
    pub code: Code,
}

/// An ABC file being made.
#[derive(Default)]
pub struct Abc {
    strings: Vec<Vec<u8>>,
    namespaces: Vec<u32>,
    multinames: Vec<(u32, u32)>,
    methods: Vec<Method>,
    classes: Vec<Class>,
}

fn index_of<T: PartialEq>(entries: &mut Vec<T>, entry: T) -> u32 {
    let at = match entries.iter().position(|known| *known == entry) {
        Some(at) => at,
        None => {
            entries.push(entry);
            entries.len() - 1
        }
    };
    // Pool entry 0 is implied.
    at as u32 + 1
}

impl Abc {
    #[must_use]
    pub fn new() -> Self {
        Self::default()
    }

    /// The string pool index of `text`.
    pub fn string(&mut self, text: &[u8]) -> u32 {
        index_of(&mut self.strings, text.to_vec())
    }

    /// The multiname index of `name` in the package namespace `package`
    /// (`b""` for the public one).
    pub fn qname(&mut self, package: &[u8], name: &[u8]) -> u32 {
        let package = self.string(package);
        let name = self.string(name);
        let namespace = index_of(&mut self.namespaces, package);
        index_of(&mut self.multinames, (namespace, name))
    }

    /// The multiname index of a full class name `package.Name`; `None`
    /// when it has no package.
    pub fn class_name(&mut self, full: &[u8]) -> Option<u32> {
        let dot = full.iter().rposition(|&byte| byte == b'.')?;
        Some(self.qname(full.get(..dot)?, full.get(dot + 1..)?))
    }

    fn method(&mut self, body: Body, init_scope: u32) -> u32 {
        self.methods.push(Method {
            parameters: body.parameters,
            max_stack: body.max_stack,
            locals: body.locals,
            init_scope,
            code: body.code.0,
        });
        self.methods.len() as u32 - 1
    }

    /// Defines the class `name` (a multiname) extending `ancestry`'s last
    /// class, with `ancestry` its whole ancestry, outermost first (each a
    /// multiname, as the script pushes them on the scope chain). `slots`
    /// are untyped instance slots; `methods` are instance methods, by name.
    /// The class initialiser does nothing.
    pub fn class(
        &mut self,
        name: u32,
        ancestry: &[u32],
        constructor: Body,
        slots: &[u32],
        methods: Vec<(u32, Body)>,
    ) -> Option<()> {
        let base = *ancestry.last()?;
        let depth = u32::try_from(ancestry.len()).ok()?;
        let class_init = self.method(
            Body {
                parameters: 0,
                max_stack: 1,
                locals: 1,
                code: Code::new().getlocal(0).pushscope().returnvoid(),
            },
            depth + 2,
        );
        let constructor = self.method(constructor, depth + 3);
        let methods = methods
            .into_iter()
            .map(|(name, body)| (name, self.method(body, depth + 3)))
            .collect();
        self.classes.push(Class {
            name,
            base,
            ancestry: ancestry.to_vec(),
            constructor,
            class_init,
            slots: slots.to_vec(),
            methods,
        });
        Some(())
    }

    /// The `DoABC` tag body (lazily initialised, unnamed): one script per
    /// class, each defining its class in slot 1 of its global object.
    #[must_use]
    pub fn do_abc(mut self) -> Option<Vec<u8>> {
        // The scripts are methods too: made before the pool is written.
        let mut scripts = Vec::with_capacity(self.classes.len());
        for index in 0..self.classes.len() {
            let class = &self.classes[index];
            let (name, base, ancestry) = (class.name, class.base, class.ancestry.clone());
            let mut code = Code::new().getlocal(0).pushscope().findpropstrict(name);
            for &ancestor in &ancestry {
                code = code.getlex(ancestor).pushscope();
            }
            code = code.getlex(base).newclass(u32::try_from(index).ok()?);
            for _ in &ancestry {
                code = code.popscope();
            }
            code = code.initproperty(name).returnvoid();
            let depth = u32::try_from(ancestry.len()).ok()?;
            let script = self.method(
                Body {
                    parameters: 0,
                    max_stack: 2,
                    locals: 1,
                    code,
                },
                1,
            );
            scripts.push((script, depth));
        }

        let mut abc = Vec::new();
        abc.extend(16u16.to_le_bytes());
        abc.extend(46u16.to_le_bytes());
        // No ints, uints or doubles.
        abc.extend([0, 0, 0]);
        put_u30(&mut abc, u32::try_from(self.strings.len() + 1).ok()?);
        for text in &self.strings {
            put_u30(&mut abc, u32::try_from(text.len()).ok()?);
            abc.extend(text);
        }
        put_u30(&mut abc, u32::try_from(self.namespaces.len() + 1).ok()?);
        for &name in &self.namespaces {
            abc.push(0x16);
            put_u30(&mut abc, name);
        }
        // No namespace sets.
        abc.push(0);
        put_u30(&mut abc, u32::try_from(self.multinames.len() + 1).ok()?);
        for &(namespace, name) in &self.multinames {
            abc.push(0x07);
            put_u30(&mut abc, namespace);
            put_u30(&mut abc, name);
        }
        put_u30(&mut abc, u32::try_from(self.methods.len()).ok()?);
        for method in &self.methods {
            // Untyped parameters and return, no name, no flags.
            put_u30(&mut abc, method.parameters);
            abc.push(0);
            abc.extend(std::iter::repeat_n(0, method.parameters as usize));
            abc.extend([0, 0]);
        }
        // No metadata.
        abc.push(0);
        put_u30(&mut abc, u32::try_from(self.classes.len()).ok()?);
        for class in &self.classes {
            put_u30(&mut abc, class.name);
            put_u30(&mut abc, class.base);
            // Sealed, no interfaces.
            abc.push(0x01);
            abc.push(0);
            put_u30(&mut abc, class.constructor);
            put_u30(&mut abc, u32::try_from(class.slots.len() + class.methods.len()).ok()?);
            for &slot in &class.slots {
                // A slot of no type and no value, numbered by the VM.
                put_u30(&mut abc, slot);
                abc.extend([0, 0, 0, 0]);
            }
            for &(name, method) in &class.methods {
                put_u30(&mut abc, name);
                abc.extend([1, 0]);
                put_u30(&mut abc, method);
            }
        }
        for class in &self.classes {
            put_u30(&mut abc, class.class_init);
            abc.push(0);
        }
        put_u30(&mut abc, u32::try_from(self.classes.len()).ok()?);
        for (index, (class, &(script, _))) in self.classes.iter().zip(&scripts).enumerate() {
            put_u30(&mut abc, script);
            // One class trait, in slot 1.
            abc.push(1);
            put_u30(&mut abc, class.name);
            abc.extend([4, 1]);
            put_u30(&mut abc, u32::try_from(index).ok()?);
        }
        put_u30(&mut abc, u32::try_from(self.methods.len()).ok()?);
        let scope_of_script = |method: usize| scripts.iter().find(|&&(script, _)| script as usize == method);
        for (index, method) in self.methods.iter().enumerate() {
            put_u30(&mut abc, u32::try_from(index).ok()?);
            put_u30(&mut abc, method.max_stack);
            put_u30(&mut abc, method.locals);
            put_u30(&mut abc, method.init_scope);
            // A script pushes the global object and each ancestor; any
            // other method pushes one scope.
            let max_scope = match scope_of_script(index) {
                Some(&(_, depth)) => depth + 2,
                None => method.init_scope + 1,
            };
            put_u30(&mut abc, max_scope);
            put_u30(&mut abc, u32::try_from(method.code.len()).ok()?);
            abc.extend(&method.code);
            // No exceptions, no traits.
            abc.extend([0, 0]);
        }
        let mut body = 1u32.to_le_bytes().to_vec();
        body.push(0);
        body.extend(abc);
        Some(body)
    }
}

/// The ancestry of a Flex `SpriteAsset`, outermost first: (package, name).
pub const SPRITE_ASSET_ANCESTRY: [(&str, &str); 7] = [
    ("", "Object"),
    ("flash.events", "EventDispatcher"),
    ("flash.display", "DisplayObject"),
    ("flash.display", "InteractiveObject"),
    ("flash.display", "DisplayObjectContainer"),
    ("flash.display", "Sprite"),
    ("mx.core", "SpriteAsset"),
];

impl Abc {
    /// The multinames of `ancestry`'s classes.
    pub fn ancestry(&mut self, ancestry: &[(&str, &str)]) -> Vec<u32> {
        ancestry
            .iter()
            .map(|(package, name)| self.qname(package.as_bytes(), name.as_bytes()))
            .collect()
    }

    /// Defines `full` (`package.Name`) as an empty sealed subclass of
    /// `mx.core.SpriteAsset`, the way the title's icon movie defines its
    /// own sprite classes: the same code, scope depths and stack sizes. The
    /// superclass is looked up when the class is first used, so the movie
    /// must define `mx.core.SpriteAsset` itself.
    pub fn sprite_asset(&mut self, full: &[u8]) -> Option<u32> {
        let ancestry = self.ancestry(&SPRITE_ASSET_ANCESTRY);
        let name = self.class_name(full)?;
        let constructor = Body {
            parameters: 0,
            max_stack: 1,
            locals: 1,
            code: Code::new().getlocal(0).pushscope().getlocal(0).constructsuper(0).returnvoid(),
        };
        self.class(name, &ancestry, constructor, &[], Vec::new())?;
        Some(name)
    }
}

#[cfg(test)]
mod tests {
    use super::{Abc, put_u30};

    #[test]
    fn u30_takes_seven_bits_a_byte_low_first() {
        let mut out = Vec::new();
        for value in [0, 0x7F, 0x80, 0x3FFF, 0x4000] {
            put_u30(&mut out, value);
        }
        assert_eq!(out, [0x00, 0x7F, 0x80, 0x01, 0xFF, 0x7F, 0x80, 0x80, 0x01]);
    }

    #[test]
    fn a_sprite_asset_class_is_compiled_as_the_titles_own_are() {
        let mut abc = Abc::new();
        abc.sprite_asset(b"platform_keys.input_icons.Main_Button_33").unwrap();
        let body = abc.do_abc().unwrap();
        // Lazily initialised, unnamed, then version 46.16.
        assert_eq!(&body[..9], &[1, 0, 0, 0, 0, 16, 0, 46, 0]);
        let at = |code: &[u8]| body.windows(code.len()).position(|window| window == code);
        // The class initialiser and constructor bodies, with their stack,
        // locals and scope depths as the title's icon movie has them.
        assert!(at(&[1, 1, 9, 10, 3, 0xD0, 0x30, 0x47]).is_some());
        assert!(at(&[1, 1, 10, 11, 6, 0xD0, 0x30, 0xD0, 0x49, 0x00, 0x47]).is_some());
        // The script: depth 1 to 9, the seven ancestors pushed and popped.
        let script = at(&[2, 1, 1, 9]).unwrap();
        let code = &body[script + 5..];
        assert_eq!(code.iter().filter(|&&op| op == 0x30).count() >= 8, true);
        assert!(at(&[0x1D; 7]).is_some());
    }
}
