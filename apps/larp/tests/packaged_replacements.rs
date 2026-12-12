#![cfg(windows)]

use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::time::{SystemTime, UNIX_EPOCH};

struct Package(PathBuf);

impl Drop for Package {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

#[test]
fn packaged_executable_names_the_missing_built_shader() {
    let nonce = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_nanos();
    let root = std::env::temp_dir().join(format!("larp-package-{}-{nonce}", std::process::id()));
    fs::create_dir(&root).unwrap();
    let package = Package(root);
    let shaders = package.0.join("bin/shader-replace");
    fs::create_dir_all(&shaders).unwrap();
    let exe = package.0.join("bin/larp.exe");
    fs::copy(env!("CARGO_BIN_EXE_larp"), &exe).unwrap();
    let input = package.0.join("input");
    fs::create_dir(&input).unwrap();

    let built = include_str!(concat!(env!("OUT_DIR"), "/shader-replacements.txt"));
    let outputs = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../target/shader-replace");
    for name in built.lines() {
        fs::copy(outputs.join(name), shaders.join(name)).unwrap();
    }
    let mut names = built.lines();
    let first = names.next().expect("a built replacement");
    let second = names.next().expect("a second built replacement");
    let run = |native: &str| {
        let output = Command::new(&exe)
            .current_dir(&package.0)
            .env("LARP_SHADER_REPLACE", &shaders)
            .env("LARP_NATIVE_SHADERS", native)
            .env("LARP_LOG", "warn")
            .env("NO_COLOR", "1")
            .arg("translate")
            .arg(&input)
            .output()
            .unwrap();
        let log = String::from_utf8_lossy(&output.stderr).into_owned();
        assert!(output.status.success(), "{log}");
        log
    };
    let warning = "files built for this executable are missing";
    let complete = run("");
    assert!(!complete.contains(warning), "{complete}");

    let hash = first.split_once('.').unwrap().0;
    let overridden = run(hash);
    assert!(!overridden.contains(warning), "{overridden}");

    fs::remove_file(shaders.join(first)).unwrap();
    let one_missing = run(hash);
    assert!(one_missing.contains(warning) && one_missing.contains(first), "{one_missing}");

    fs::remove_file(shaders.join(second)).unwrap();
    let two_missing = run("");
    assert!(two_missing.contains(warning), "{two_missing}");
    for name in [first, second] {
        assert!(two_missing.contains(name), "{two_missing}");
    }
}
