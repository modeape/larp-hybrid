use super::registration_tests::TestDir;
use super::*;
use std::fs;
use std::io;

const INJECTED_ERROR: &str = "injected shader write failure";

struct FailAfter {
    file: fs::File,
    remaining: usize,
}

impl Write for FailAfter {
    fn write(&mut self, bytes: &[u8]) -> io::Result<usize> {
        if self.remaining == 0 && !bytes.is_empty() {
            return Err(io::Error::other(INJECTED_ERROR));
        }
        let count = self.file.write(&bytes[..bytes.len().min(self.remaining)])?;
        self.remaining -= count;
        Ok(count)
    }

    fn flush(&mut self) -> io::Result<()> {
        self.file.flush()
    }
}

fn note_shader(noted: &Mutex<Option<Noted>>, shader: &Arc<Shader>) {
    let mut record = Record::new(false);
    record.shader(shader);
    let key =
        super::super::make::key_of(std::iter::once((shader.stage, shader.hash.as_str())), None);
    noted
        .lock()
        .unwrap()
        .as_mut()
        .unwrap()
        .note(&key, &record, std::slice::from_ref(shader));
}

fn check_containers(bytes: &[u8], expected: &[&Arc<Shader>]) -> u64 {
    let mut expected = expected.iter();
    let whole = visit_shaders(bytes, |hash, body| {
        let shader = expected
            .next()
            .expect("unexpected or duplicate shader record");
        assert_eq!(&hash.to_hex()[..16], shader.hash.as_str());
        assert_eq!(body.len(), shader.container.len());
        assert!(
            body == shader.container.as_slice(),
            "wrong bytes for shader {}",
            shader.hash
        );
    });
    assert!(expected.next().is_none(), "missing shader record");
    whole
}

#[test]
fn retry_replaces_a_partial_shader_write_before_publishing_recipes() {
    let scratch = TestDir::new();
    let dir = scratch.0.as_path();
    let existing = super::super::shader("compute", b"already committed shader");
    let first = super::super::shader("compute", &vec![0x31; 256 * 1024]);
    let second = super::super::shader("compute", &vec![0x72; 256 * 1024]);
    let noted = Mutex::new(Some(Noted::default()));
    let mut disk = None;
    let shaders_path = dir.join(SHADERS_FILE);
    let recipes_path = dir.join(FILE);

    note_shader(&noted, &existing);
    assert_eq!(
        save_to(dir, &mut disk, &noted, append_shaders)
            .unwrap()
            .unwrap(),
        (1, 1)
    );
    let shaders_before = fs::read(&shaders_path).unwrap();
    let recipes_before = fs::read(&recipes_path).unwrap();

    note_shader(&noted, &first);
    note_shader(&noted, &second);
    let through_first = 4 + first.container.len();
    let fail_after = through_first + 4 + second.container.len() / 2;
    let failed = save_to(dir, &mut disk, &noted, |path, whole, shaders| {
        assert_eq!(whole, shaders_before.len() as u64);
        let file = FailAfter {
            file: open_at(path, whole)?,
            remaining: fail_after,
        };
        let mut out = buffered_writer(file);
        let whole = write_records(
            &mut out,
            whole,
            SHADERS_TAG,
            shaders.iter().map(|shader| shader.container.as_slice()),
        )?;
        out.flush()?;
        Ok(whole)
    });
    assert_eq!(failed.unwrap().unwrap_err().to_string(), INJECTED_ERROR);
    let partial = fs::read(&shaders_path).unwrap();
    assert_eq!(partial.len(), shaders_before.len() + fail_after);
    assert!(partial.starts_with(&shaders_before));
    let complete_prefix = (shaders_before.len() + through_first) as u64;
    assert_eq!(
        check_containers(&partial, &[&existing, &first]),
        complete_prefix
    );
    assert_eq!(
        shader_index(&shaders_path).unwrap(),
        (
            HashSet::from([existing.hash.clone(), first.hash.clone()]),
            complete_prefix
        )
    );
    assert_eq!(fs::read(&recipes_path).unwrap(), recipes_before);

    assert_eq!(
        save_to(dir, &mut disk, &noted, append_shaders)
            .unwrap()
            .unwrap(),
        (2, 3)
    );
    let saved_shaders = fs::read(&shaders_path).unwrap();
    let expected_shaders = [&existing, &first, &second];
    assert_eq!(
        check_containers(&saved_shaders, &expected_shaders),
        saved_shaders.len() as u64
    );
    let saved_recipes = fs::read(&recipes_path).unwrap();
    let (recipes, whole) = parse(&saved_recipes);
    assert_eq!(whole, saved_recipes.len() as u64);
    assert_eq!(recipes.len(), expected_shaders.len());
    for (recipe, shader) in recipes.iter().zip(expected_shaders) {
        assert_eq!(
            recipe.shaders(),
            &[(shader.stage, u64::from_str_radix(&shader.hash, 16).unwrap())]
        );
    }
}

fn save_draws(dir: &Path, disk: &mut Option<Disk>, keys: &[&str]) {
    let noted = Mutex::new(Some(Noted {
        fresh_drawn: keys.iter().map(|key| key.to_string()).collect(),
        ..Noted::default()
    }));
    save_to(dir, disk, &noted, append_shaders).unwrap().unwrap();
}

#[test]
fn drawn_retry_keeps_complete_lines_and_replaces_only_the_fragment() {
    let scratch = TestDir::new();
    let dir = &scratch.0;
    let path = dir.join(DRAWN_FILE);
    let mut disk = None;
    let a = "a".repeat(32);
    let b = "b".repeat(32);
    let c = "c".repeat(32);
    let d = "d".repeat(32);
    save_draws(dir, &mut disk, &[&a]);

    // One whole line and a prefix made it to disk before the batch failed.
    let mut writer = FailAfter {
        file: OpenOptions::new().append(true).open(&path).unwrap(),
        remaining: 33 + 13,
    };
    assert!(writer.write_all(format!("{b}\n{c}\n").as_bytes()).is_err());
    drop(writer);
    assert_eq!(fs::metadata(&path).unwrap().len(), 33 + 33 + 13);

    // A new draw can arrive before the failed batch is retried.
    save_draws(dir, &mut disk, &[&d, &b, &c]);
    assert_eq!(fs::read_to_string(&path).unwrap(), format!("{a}\n{b}\n{d}\n{c}\n"));
}

#[test]
fn drawn_restart_keeps_a_full_key_without_a_newline_but_drops_a_short_tail() {
    let scratch = TestDir::new();
    let dir = &scratch.0;
    let path = dir.join(DRAWN_FILE);
    let a = "a".repeat(32);
    let b = "b".repeat(32);
    let c = "c".repeat(32);
    for len in [0, 1, 13, 31, 32] {
        fs::write(&path, format!("{a}\r\n{}", &b[..len])).unwrap();
        save_draws(dir, &mut None, &[&c, &b]);
        let expected = if len == 32 {
            format!("{a}\r\n{b}\n{c}\n")
        } else {
            format!("{a}\r\n{c}\n{b}\n")
        };
        assert_eq!(fs::read_to_string(&path).unwrap(), expected, "tail of {len} bytes");
    }
}

#[test]
fn drawn_recovery_preserves_unfamiliar_unterminated_records() {
    let scratch = TestDir::new();
    let path = scratch.0.join(DRAWN_FILE);
    let key = "a".repeat(32);
    let next = "c".repeat(32);
    for tail in ["legacy-key", &"b".repeat(33), &format!(" {key} ")] {
        fs::write(&path, tail).unwrap();
        save_draws(&scratch.0, &mut None, &[&next]);
        assert_eq!(fs::read_to_string(&path).unwrap(), format!("{tail}\n{next}\n"));
    }
}

#[test]
fn quad_append_keeps_keys_separate_across_restarts() {
    const A: &str = "0123456789abcdef0123456789abcdef";
    const B: &str = "fedcba9876543210fedcba9876543210";
    for ending in ["", "\n", "\r\n"] {
        let scratch = TestDir::new();
        let dir = scratch.0.as_path();
        let path = dir.join(QUADS_FILE);
        fs::write(&path, format!("{A}{ending}")).unwrap();
        let noted = Mutex::new(Some(Noted {
            fresh_quads: vec![A.into(), B.into()],
            ..Default::default()
        }));
        save_to(dir, &mut None, &noted, append_shaders)
            .unwrap()
            .unwrap();

        assert_eq!(
            read_key_file(dir, QUADS_FILE),
            HashSet::from([A.into(), B.into()])
        );
        let separator = if ending.is_empty() { "\n" } else { ending };
        assert_eq!(
            fs::read_to_string(path).unwrap(),
            format!("{A}{separator}{B}\n")
        );
    }
}

#[test]
fn quad_retry_after_a_partial_line_keeps_the_next_batch_readable() {
    let scratch = TestDir::new();
    let dir = scratch.0.as_path();
    let path = dir.join(QUADS_FILE);
    let key = "0123456789abcdef0123456789abcdef";
    let noted = Mutex::new(Some(Noted {
        fresh_quads: vec![key.into()],
        ..Default::default()
    }));
    let mut disk = Some(Disk::read(dir).unwrap());

    // Force an append error, then model a short write left on disk before
    // the queued batch is retried with the same in-memory index.
    fs::create_dir(&path).unwrap();
    assert!(
        save_to(dir, &mut disk, &noted, append_shaders)
            .unwrap()
            .is_err()
    );
    fs::remove_dir(&path).unwrap();
    fs::write(&path, &key[..8]).unwrap();
    save_to(dir, &mut disk, &noted, append_shaders)
        .unwrap()
        .unwrap();
    assert!(read_key_file(dir, QUADS_FILE).contains(key));
}

#[test]
fn new_and_empty_quad_files_start_with_the_first_key() {
    let scratch = TestDir::new();
    let path = scratch.0.join(QUADS_FILE);
    let keys = ["first".to_owned(), "second".to_owned()];
    append_quads(&path, &keys).unwrap();
    assert_eq!(fs::read_to_string(&path).unwrap(), "first\nsecond\n");
    fs::write(&path, "").unwrap();
    append_quads(&path, &keys).unwrap();
    assert_eq!(fs::read_to_string(path).unwrap(), "first\nsecond\n");
}
