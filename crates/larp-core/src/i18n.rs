//! In-process display language. Protocol text and saved option values are kept in English.

use std::borrow::Cow;
use std::fmt::Display;
use std::sync::atomic::{AtomicUsize, Ordering};

pub const LANGUAGE: &str = "LARP_LANGUAGE";

struct Catalog {
    tag: &'static str,
    name: &'static str,
    aliases: &'static [&'static str],
    messages: &'static [(&'static str, &'static str)],
}

impl Catalog {
    fn message(&self, key: &str) -> Option<&'static str> {
        let index = self.messages.binary_search_by_key(&key, |&(key, _)| key).ok()?;
        Some(self.messages[index].1)
    }
}

include!(concat!(env!("OUT_DIR"), "/locales.rs"));

const UNSET: usize = usize::MAX;
static SELECTED: AtomicUsize = AtomicUsize::new(UNSET);

fn find_index(tag: &str) -> Option<usize> {
    let tag = tag.trim().split(['.', '@']).next().unwrap_or_default();
    let tag = if tag.contains('_') { Cow::Owned(tag.replace('_', "-")) } else { Cow::Borrowed(tag) };
    let mut candidate = tag.as_ref();
    loop {
        if let Some(index) = CATALOGS
            .iter()
            .position(|locale| {
                locale.tag.eq_ignore_ascii_case(candidate)
                    || locale.aliases.iter().any(|alias| alias.eq_ignore_ascii_case(candidate))
            })
        {
            return Some(index);
        }
        (candidate, _) = candidate.rsplit_once('-')?;
    }
}

pub fn languages() -> impl Iterator<Item = (&'static str, &'static str)> {
    CATALOGS.iter().map(|locale| (locale.tag, locale.name))
}

pub fn language_tag(tag: &str) -> Option<&'static str> {
    find_index(tag).map(|idx| CATALOGS[idx].tag)
}

pub fn language_name(tag: &str) -> Option<&'static str> {
    find_index(tag).map(|idx| CATALOGS[idx].name)
}

fn select_index<T: AsRef<str>>(
    explicit: Option<&str>,
    env: Option<&str>,
    system: impl IntoIterator<Item = T>,
) -> usize {
    fn non_empty(s: Option<&str>) -> Option<&str> {
        s.map(str::trim).filter(|tag| !tag.is_empty())
    }
    let idx = match non_empty(explicit).or_else(|| non_empty(env)) {
        Some(tag) if !tag.eq_ignore_ascii_case("auto") && !tag.eq_ignore_ascii_case("system") => find_index(tag),
        _ => system.into_iter().find_map(|tag| find_index(tag.as_ref())),
    };
    idx.unwrap_or(ENGLISH)
}

pub fn initialize(explicit: Option<&str>) {
    let specified = explicit.map(str::trim).filter(|tag| !tag.is_empty());
    let env = specified.is_none().then(|| std::env::var(LANGUAGE).ok()).flatten();
    let system = std::iter::once_with(system_languages).flatten();
    let idx = select_index(specified, env.as_deref(), system);
    SELECTED.store(idx, Ordering::Release);
}

/// Switches the active language at runtime (for example from the F10 settings menu).
/// Passing `None`, `"auto"`, or `"system"` falls back to the OS language.
pub fn set_language(tag: Option<&str>) {
    let idx = match tag.map(str::trim).filter(|s| !s.is_empty()) {
        Some(t) if !t.eq_ignore_ascii_case("auto") && !t.eq_ignore_ascii_case("system") => {
            find_index(t).unwrap_or(ENGLISH)
        }
        _ => system_languages().into_iter().find_map(|t| find_index(&t)).unwrap_or(ENGLISH),
    };
    SELECTED.store(idx, Ordering::Release);
}

/// Parses NUL-separated UTF-16 language tags, stopping at the first empty tag.
fn parse_ui_languages(names: &[u16]) -> Vec<String> {
    names
        .split(|&unit| unit == 0)
        .take_while(|tag| !tag.is_empty())
        .map(String::from_utf16_lossy)
        .collect()
}

/// Runs the two-call `GetUserPreferredUILanguages` sequence through `query`, retrying when the
/// data call fails with `ERROR_INSUFFICIENT_BUFFER` instead of silently falling back to English.
/// Each retry asks for the required size again, since the list can grow between calls, and uses
/// the larger of that size and double the buffer that failed. `query` receives the buffer
/// capacity in UTF-16 units (0 means a null-buffer size query) and returns the buffer contents
/// on success or the Win32 error code on failure.
fn ui_languages_with_retry(
    mut query: impl FnMut(usize) -> Result<Vec<u16>, i32>,
) -> Result<Vec<String>, i32> {
    const ERROR_INSUFFICIENT_BUFFER: i32 = 122;
    const MAX_ATTEMPTS: usize = 4;

    // First call: a null buffer queries the required count of UTF-16 units.
    let mut size = query(0)?.len().max(1);
    for attempt in 0..MAX_ATTEMPTS {
        match query(size) {
            Ok(names) => return Ok(parse_ui_languages(&names)),
            Err(ERROR_INSUFFICIENT_BUFFER) if attempt + 1 < MAX_ATTEMPTS => {
                let required = query(0)?.len();
                size = required.max(size.saturating_mul(2));
            }
            Err(code) => return Err(code),
        }
    }
    Err(ERROR_INSUFFICIENT_BUFFER)
}

/// One `GetUserPreferredUILanguages` call, with the Win32 call itself injected as `api`.
///
/// `api` receives the buffer (`None` for the size query, otherwise exactly `capacity` UTF-16
/// units) and the `pcchLanguagesBuffer` in/out value, and returns whether the call succeeded.
/// That value is the buffer capacity in units on input (0 for the null-buffer size query) and the
/// units written, or required, on output. Passing 0 together with a non-null buffer makes the
/// real call fail every time, so the input must be `capacity`. `last_error` is read only after a
/// failed call. A successful size query returns a zeroed buffer of the reported length.
#[cfg_attr(not(windows), allow(dead_code))]
fn ui_languages_call(
    capacity: usize,
    api: impl FnOnce(Option<&mut [u16]>, &mut u32) -> bool,
    last_error: impl FnOnce() -> i32,
) -> Result<Vec<u16>, i32> {
    let mut size = capacity as u32;
    let mut scratch = vec![0u16; capacity];
    let ok = api(if capacity == 0 { None } else { Some(&mut scratch) }, &mut size);
    if !ok {
        return Err(last_error());
    }
    if capacity == 0 {
        // Size query: the API reports the required unit count in `size`. Return a buffer of
        // that length so the retry helper uses it as the capacity of the data call.
        Ok(vec![0u16; size as usize])
    } else {
        Ok(scratch)
    }
}

#[cfg(windows)]
fn system_languages() -> Vec<String> {
    #[link(name = "kernel32")]
    unsafe extern "system" {
        fn GetUserPreferredUILanguages(flags: u32, count: *mut u32, names: *mut u16, size: *mut u32) -> i32;
    }

    const MUI_LANGUAGE_NAME: u32 = 8;
    let result = ui_languages_with_retry(|capacity| {
        ui_languages_call(
            capacity,
            |names, size| {
                let mut count = 0u32;
                // SAFETY: `names` is either None (null, with `*size == 0`, a size query) or a
                // buffer of exactly `*size` UTF-16 units, as the API requires.
                unsafe {
                    GetUserPreferredUILanguages(
                        MUI_LANGUAGE_NAME,
                        &mut count,
                        names.map_or(std::ptr::null_mut(), |n| n.as_mut_ptr()),
                        size,
                    ) != 0
                }
            },
            || std::io::Error::last_os_error().raw_os_error().unwrap_or(0),
        )
    });
    result.unwrap_or_default()
}

#[cfg(not(windows))]
fn system_languages() -> Vec<String> {
    ["LC_ALL", "LC_MESSAGES", "LANG"]
        .into_iter()
        .find_map(|key| std::env::var(key).ok().filter(|tag| !tag.is_empty()))
        .into_iter()
        .collect()
}

fn current_catalog() -> &'static Catalog {
    let idx = SELECTED.load(Ordering::Acquire);
    if idx < CATALOGS.len() {
        &CATALOGS[idx]
    } else {
        &CATALOGS[ENGLISH]
    }
}

pub fn language() -> &'static str {
    current_catalog().tag
}

pub fn lookup(key: &str) -> Option<&'static str> {
    lookup_in(current_catalog(), key)
}

pub fn text(key: &str) -> &str {
    lookup(key).unwrap_or(key)
}

fn lookup_in(selected: &'static Catalog, key: &str) -> Option<&'static str> {
    selected.message(key).or_else(|| CATALOGS[ENGLISH].message(key))
}

fn format_template(mut message: &str, args: &[&dyn Display]) -> String {
    use std::fmt::Write;

    let mut out = String::with_capacity(message.len());
    while let Some((before, rest)) = message.split_once('{') {
        out.push_str(before);
        if let Some((index, after)) = rest.split_once('}')
            && let Ok(index) = index.parse::<usize>()
            && let Some(value) = args.get(index)
        {
            write!(out, "{value}").unwrap();
            message = after;
        } else {
            out.push('{');
            message = rest;
        }
    }
    out.push_str(message);
    out
}

pub fn format(key: &str, args: &[&dyn Display]) -> String {
    format_template(text(key), args)
}

/// Terminal / overlay column width of a single Unicode scalar value:
/// 2 for CJK / full-width characters, 1 for ASCII and European Latin.
pub fn char_width(c: char) -> usize {
    let cp = c as u32;
    if matches!(
        cp,
        0x1100..=0x115F
            | 0x2E80..=0x303E
            | 0x3040..=0xA4CF
            | 0xAC00..=0xD7A3
            | 0xF900..=0xFAFF
            | 0xFE10..=0xFE6F
            | 0xFF00..=0xFF60
            | 0xFFE0..=0xFFE6
            | 0x20000..=0x2FFFD
    ) {
        2
    } else {
        1
    }
}

/// Total overlay column width of `text`.
pub fn display_width(text: &str) -> usize {
    text.chars().map(char_width).sum()
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::BTreeSet;

    #[test]
    fn tags_normalise_separators_encodings_aliases_and_subtags() {
        assert_eq!(language_tag("en"), Some("en"));
        assert_eq!(language_tag("en-GB"), Some("en"));
        assert_eq!(language_tag("en_US.UTF-8"), Some("en"));
        assert_eq!(language_tag("de-AT"), Some("de"));
        assert_eq!(language_tag("fr-CA"), Some("fr"));
        assert_eq!(language_tag("es-ES"), Some("es"));
        assert_eq!(language_tag("es_MX.UTF-8"), Some("es"));
        assert_eq!(language_tag("pl-PL"), Some("pl"));
        assert_eq!(language_tag("pt"), Some("pt-BR"));
        assert_eq!(language_tag("pt-BR"), Some("pt-BR"));
        assert_eq!(language_tag("pt_BR.UTF-8"), Some("pt-BR"));
        assert_eq!(language_tag("ru"), Some("ru"));
        assert_eq!(language_tag("ru-RU"), Some("ru"));
        assert_eq!(language_tag("ru_RU.UTF-8"), Some("ru"));
        assert_eq!(language_tag("tr-TR"), Some("tr"));
        assert_eq!(language_tag("ZH_cn.UTF-8@Hans"), Some("zh-CN"));
        assert_eq!(language_tag("zh-Hant-TW"), Some("zh-TW"));
        assert_eq!(language_tag("zh-HK"), Some("zh-TW"));
        assert_eq!(language_tag("  zh-CN  "), Some("zh-CN"));
        assert_eq!(language_tag(""), None);
        assert_eq!(language_tag("xx-YY"), None);
    }

    #[test]
    fn explicit_overrides_environment_and_system_while_auto_uses_system() {
        let tag = |idx: usize| CATALOGS[idx].tag;

        assert_eq!(tag(select_index(Some("en"), Some("zh-CN"), ["zh-CN"])), "en");
        assert_eq!(tag(select_index(Some("   "), Some("zh-CN"), ["en"])), "zh-CN");
        assert_eq!(
            tag(select_index(Some("auto"), Some("en"), ["xx_YY.UTF-8", "zh_CN.UTF-8"])),
            "zh-CN"
        );
        assert_eq!(tag(select_index(None, Some("SYSTEM"), ["de-DE"])), "de");
        // An unknown explicit tag falls back to English rather than picking a different language.
        assert_eq!(tag(select_index(Some("xx-YY"), Some("zh-CN"), ["zh-CN"])), "en");
    }

    #[test]
    fn templates_replace_numbered_arguments_and_keep_other_braces_literal() {
        assert_eq!(
            format_template("{1} of {0} ({0} again)", &[&"two", &1]),
            "1 of two (two again)"
        );
        assert_eq!(
            format_template("missing {2}, named {name}, trailing {", &[&"a"]),
            "missing {2}, named {name}, trailing {"
        );
    }

    /// Encodes NUL-terminated UTF-16 tags, optionally padded to `capacity` units.
    fn encode_tags(tags: &[&str], capacity: usize) -> Vec<u16> {
        let mut units = Vec::new();
        for tag in tags {
            units.extend(tag.encode_utf16());
            units.push(0);
        }
        units.resize(capacity, 0);
        units
    }

    #[test]
    fn ui_language_query_happy_path_parses_tags_unchanged() {
        // A fake query that reports size 12 and succeeds with a 12-unit buffer returns the
        // same languages as the pre-fix two-call sequence.
        let result = ui_languages_with_retry(|capacity| {
            if capacity == 0 {
                // Size query: "en-US\0de-DE\0" is 12 UTF-16 units.
                return Ok(encode_tags(&["en-US", "de-DE"], 12));
            }
            assert_eq!(capacity, 12, "helper must use the reported size");
            Ok(encode_tags(&["en-US", "de-DE"], capacity))
        })
        .unwrap();
        assert_eq!(result, ["en-US", "de-DE"]);
    }

    #[test]
    fn ui_language_query_retries_on_insufficient_buffer_instead_of_dropping_languages() {
        // The size query reports 12 units, but the API fails the 12-unit call with
        // ERROR_INSUFFICIENT_BUFFER and only succeeds with a doubled buffer. Pre-fix code
        // returned Vec::new() here; the retry must recover the languages. The fresh size
        // query still says 12, so the retry falls back to doubling.
        let mut calls = 0;
        let result = ui_languages_with_retry(|capacity| {
            calls += 1;
            match capacity {
                0 => Ok(encode_tags(&["en-US", "de-DE"], 12)),
                12 => Err(122), // ERROR_INSUFFICIENT_BUFFER
                24 => Ok(encode_tags(&["en-US", "de-DE"], 24)),
                other => panic!("unexpected buffer capacity {other}"),
            }
        })
        .unwrap();
        assert_eq!(calls, 4, "expected two size queries and two data calls");
        assert_eq!(result, ["en-US", "de-DE"]);
    }

    /// A fake `GetUserPreferredUILanguages` that enforces the real contract: with a buffer,
    /// `*size` is the capacity on input and the call fails unless it covers `needed` units.
    fn fake_api(
        needed: usize,
        names: &[&str],
    ) -> impl Fn(Option<&mut [u16]>, &mut u32) -> bool + use<> {
        let tags = encode_tags(names, needed);
        move |buf, size| match buf {
            None => {
                *size = needed as u32;
                true
            }
            Some(buf) => {
                if (*size as usize) < needed || buf.len() < needed {
                    return false;
                }
                buf[..needed].copy_from_slice(&tags);
                *size = needed as u32;
                true
            }
        }
    }

    #[test]
    fn ui_languages_call_passes_the_capacity_as_the_in_out_size() {
        // Regression: the data call passed size 0 with a non-null buffer, which the real API
        // rejects every time, so Windows always fell back to English.
        let r = ui_languages_call(
            12,
            |buf, size| {
                assert_eq!(buf.map(|b| b.len()), Some(12));
                assert_eq!(*size, 12, "capacity must be the input size");
                true
            },
            || panic!("no error expected"),
        );
        assert_eq!(r.unwrap().len(), 12);
        let r = ui_languages_call(
            0,
            |buf, size| {
                assert!(buf.is_none(), "size query uses a null buffer");
                assert_eq!(*size, 0);
                *size = 7;
                true
            },
            || panic!("no error expected"),
        );
        assert_eq!(r.unwrap(), vec![0u16; 7]);
    }

    #[test]
    fn ui_languages_call_reports_the_last_error_on_failure() {
        let r = ui_languages_call(4, |_, _| false, || 122);
        assert_eq!(r, Err(122));
    }

    /// The real call: Windows always has at least one UI language. A data call
    /// that passes size 0 with a buffer fails every time and returns nothing.
    #[cfg(windows)]
    #[test]
    fn system_languages_reports_at_least_one_language() {
        let tags = system_languages();
        assert!(!tags.is_empty(), "GetUserPreferredUILanguages returned no language");
    }

    #[test]
    fn ui_languages_succeed_through_the_real_call_contract() {
        let needed = 12; // "en-US\0de-DE\0"
        let api = fake_api(needed, &["en-US", "de-DE"]);
        let result = ui_languages_with_retry(|capacity| ui_languages_call(capacity, &api, || 122));
        assert_eq!(result.unwrap(), ["en-US", "de-DE"]);
    }

    #[test]
    fn ui_languages_retry_with_the_size_the_api_reports_after_a_jump() {
        // The list grows from 7 to 61 units between the size query and the data call.
        // Doubling alone tries 7, 14, 28 and 56 and never reaches 61, so the retry must
        // use the size a fresh query reports.
        let grown = fake_api(61, &["en-US", "de-DE", "fr-FR"]);
        let size_queries = std::cell::Cell::new(0);
        let mut capacities = Vec::new();
        let result = ui_languages_with_retry(|capacity| {
            capacities.push(capacity);
            ui_languages_call(
                capacity,
                |buf, size| {
                    if buf.is_none() {
                        size_queries.set(size_queries.get() + 1);
                        if size_queries.get() == 1 {
                            *size = 7;
                            return true;
                        }
                    }
                    grown(buf, size)
                },
                || 122,
            )
        });
        assert_eq!(result.unwrap(), ["en-US", "de-DE", "fr-FR"]);
        assert_eq!(capacities, [0, 7, 0, 61]);
    }

    #[test]
    fn ui_languages_grow_when_the_list_grows_after_the_size_query() {
        // The size query reports 12 units, then the list grows to 20: the 12-unit data call
        // fails with ERROR_INSUFFICIENT_BUFFER and the doubled 24-unit call succeeds.
        let grown = fake_api(20, &["en-US", "de-DE", "fr"]);
        let result = ui_languages_with_retry(|capacity| {
            ui_languages_call(
                capacity,
                |buf, size| {
                    if buf.is_none() {
                        *size = 12;
                        return true;
                    }
                    grown(buf, size)
                },
                || 122,
            )
        });
        assert_eq!(result.unwrap(), ["en-US", "de-DE", "fr"]);
    }

    #[test]
    fn display_width_counts_cjk_double_and_latin_single() {
        assert_eq!(display_width("Settings"), 8);
        assert_eq!(display_width("Français / Türkçe / Łódź"), 24);
        assert_eq!(display_width("设置 Settings"), 13);
        assert_eq!(display_width("繁體中文"), 8);
    }

    fn placeholders(text: &str) -> BTreeSet<&str> {
        let mut set = BTreeSet::new();
        let mut rest = text;
        while let Some((_, after_open)) = rest.split_once('{') {
            if let Some((token, after_close)) = after_open.split_once('}') {
                set.insert(token);
                rest = after_close;
            } else {
                break;
            }
        }
        set
    }

    #[test]
    fn every_catalog_is_sorted_unique_complete_and_keeps_english_placeholders() {
        let english = &CATALOGS[ENGLISH];
        assert_eq!(CATALOGS.len(), 11, "expected 11 bundled languages");
        let mut seen_names = Vec::<&str>::new();
        for locale in CATALOGS {
            for id in std::iter::once(locale.tag).chain(locale.aliases.iter().copied()) {
                assert!(
                    !seen_names.iter().any(|prev| prev.eq_ignore_ascii_case(id)),
                    "duplicate locale tag or alias {id:?}"
                );
                seen_names.push(id);
            }
            for pair in locale.messages.windows(2) {
                assert!(
                    pair[0].0 < pair[1].0,
                    "{}: unsorted keys {:?} >= {:?}",
                    locale.tag,
                    pair[0].0,
                    pair[1].0
                );
            }
            assert_eq!(
                locale.messages.len(),
                english.messages.len(),
                "{}: must translate every English key (got {} of {})",
                locale.tag,
                locale.messages.len(),
                english.messages.len()
            );
            for &(key, translated) in locale.messages {
                let base = english
                    .message(key)
                    .unwrap_or_else(|| panic!("{}: key {key:?} missing in English", locale.tag));
                assert_eq!(
                    placeholders(translated),
                    placeholders(base),
                    "{}: placeholder mismatch on {key:?}",
                    locale.tag
                );
            }
        }
    }
}
