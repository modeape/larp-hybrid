use std::fs::File;
use std::io::{ErrorKind, Write};
use std::process::Command;

pub(super) fn disassemble(bytes: &[u8]) -> String {
    let pid = std::process::id();
    let (path, mut file) = (0u64..)
        .find_map(|index| {
            let path = std::env::temp_dir().join(format!("larp-shader-{pid}-{index}.dxil"));
            match File::create_new(&path) {
                Ok(file) => Some((path, file)),
                Err(e) if e.kind() == ErrorKind::AlreadyExists => None,
                Err(e) => panic!("create temporary DXIL: {e}"),
            }
        })
        .expect("available temporary DXIL name");
    let written = file.write_all(bytes);
    drop(file);
    let result = written.and_then(|()| Command::new("dxc").arg("-dumpbin").arg(&path).output());
    std::fs::remove_file(path).expect("remove emitted DXIL");
    let output = result.expect("write DXIL and run dxc from PATH");
    assert!(
        output.status.success(),
        "dxc -dumpbin: {}",
        String::from_utf8_lossy(&output.stderr)
    );
    String::from_utf8(output.stdout).expect("DXIL listing")
}
