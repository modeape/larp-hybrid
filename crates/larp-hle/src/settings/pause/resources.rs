//! Edits the two known RBF resources using bytes read from the title.
//! Offsets are relative to the complete, hash-checked Series 1.0.2.1 resources.

use std::{ops::Range, sync::OnceLock};

pub(super) const PREFIX_LEN: usize = 4096;

pub(super) struct Resource {
    prefix: &'static str,
    original: &'static str,
    pub size: usize,
    edit: fn(&[u8]) -> Vec<u8>,
    pub patched: OnceLock<Vec<u8>>,
}

impl Resource {
    pub fn matches(&self, prefix: blake3::Hash) -> bool {
        prefix.to_hex().as_str() == self.prefix
    }

    pub fn patch(&self, original: &[u8]) -> Option<Vec<u8>> {
        (blake3::hash(original).to_hex().as_str() == self.original).then(|| (self.edit)(original))
    }
}

pub(super) static RESOURCES: [Resource; 2] = [
    Resource {
        prefix: "60a78c146b9d12f379a708de591e7bb83165c218541c32ced23c6c14438ceebd",
        original: "59c81740e002a54dceca862864511dc964e4be007b849cf9b01739eec336feb5",
        size: 106_766,
        edit: screen,
        patched: OnceLock::new(),
    },
    Resource {
        prefix: "0f78236c8ecf2d1c0c363416a0a29638e1fdd687cbba7749a5dd0f3f897875f0",
        original: "22339b366acc34cad6db56ebf0ce7b7a7be8a9aa7a6ee0f015c8555ae278a0d4",
        size: 10_614,
        edit: flow,
        patched: OnceLock::new(),
    },
];

/// The selected object has already declared all the descriptors it uses.
/// Its clone only changes values, retaining the existing name indices.
fn clone_object(
    source: &[u8],
    span: Range<usize>,
    edits: &[(Range<usize>, &str, bool)],
) -> Vec<u8> {
    let mut result = Vec::new();
    let mut cursor = span.start;
    for (range, value, nul_terminated) in edits {
        result.extend_from_slice(&source[cursor..range.start]);
        if *nul_terminated {
            result.extend_from_slice(&((value.len() + 1) as u32).to_le_bytes());
            result.extend_from_slice(value.as_bytes());
            result.push(0);
        } else {
            result.extend_from_slice(&(value.len() as u16).to_le_bytes());
            result.extend_from_slice(value.as_bytes());
        }
        cursor = range.end;
    }
    result.extend_from_slice(&source[cursor..span.end]);
    result
}

fn screen(source: &[u8]) -> Vec<u8> {
    let row = clone_object(
        source,
        42_533..49_476,
        &[
            (43_104..43_120, "to_larp_settings", true),
            (44_918..44_948, "PREFAB_List_Item_LarpSettings", true),
            (46_404..46_423, "index_game", true),
            (46_897..46_922, "index_game_focus", true),
            (48_906..48_922, "LARP_PAUSE_SETTINGS", true),
        ],
    );
    let (before, after) = source.split_at(49_476);
    [before, &row, after].concat()
}

fn flow(source: &[u8]) -> Vec<u8> {
    let link = clone_object(
        source,
        3_909..3_983,
        &[
            (3_919..3_932, "to_larp_settings", false),
            (3_958..3_975, "larp_settings_event", true),
        ],
    );
    let event = clone_object(
        source,
        8_026..8_187,
        &[
            (8_044..8_063, "larp_settings_event", true),
            (8_111..8_125, "LARP_OPEN_SETTINGS", true),
        ],
    );
    let return_link = clone_object(source, 5_436..5_540, &[(5_454..5_460, "next", false)]);
    let close_objects = [0xff; 4];
    [
        &source[..3_983],
        &link,
        &source[3_983..10_323],
        &event,
        &return_link,
        &close_objects,
        &source[10_323..],
    ]
    .concat()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn fixture(size: usize, fields: &[(Range<usize>, bool)]) -> Vec<u8> {
        // Deterministic noise makes accidentally copying from the wrong offset visible.
        let mut state = 0x1234_5678u32;
        let mut bytes: Vec<u8> = (0..size)
            .map(|_| {
                state ^= state << 13;
                state ^= state >> 17;
                state ^= state << 5;
                state as u8
            })
            .collect();
        for (span, nul_terminated) in fields {
            let field = &mut bytes[span.clone()];
            field.fill(b'x');
            if *nul_terminated {
                let len = (field.len() - 4) as u32;
                field[..4].copy_from_slice(&len.to_le_bytes());
                *field.last_mut().unwrap() = 0;
            } else {
                let len = (field.len() - 2) as u16;
                field[..2].copy_from_slice(&len.to_le_bytes());
            }
        }
        bytes
    }

    #[test]
    fn screen_clones_one_row_and_preserves_surrounding_bytes() {
        let source = fixture(
            106_766,
            &[
                (43_104..43_120, true),
                (44_918..44_948, true),
                (46_404..46_423, true),
                (46_897..46_922, true),
                (48_906..48_922, true),
            ],
        );
        let expected = [
            &source[..49_476],
            &source[42_533..43_104],
            b"\x11\0\0\0to_larp_settings\0",
            &source[43_120..44_918],
            b"\x1e\0\0\0PREFAB_List_Item_LarpSettings\0",
            &source[44_948..46_404],
            b"\x0b\0\0\0index_game\0",
            &source[46_423..46_897],
            b"\x11\0\0\0index_game_focus\0",
            &source[46_922..48_906],
            b"\x14\0\0\0LARP_PAUSE_SETTINGS\0",
            &source[48_922..49_476],
            &source[49_476..],
        ]
        .concat();
        assert_eq!(screen(&source).as_slice(), expected.as_slice());
    }

    #[test]
    fn flow_inserts_links_and_event_and_preserves_surrounding_bytes() {
        let source = fixture(
            10_614,
            &[
                (3_919..3_932, false),
                (3_958..3_975, true),
                (8_044..8_063, true),
                (8_111..8_125, true),
                (5_454..5_460, false),
            ],
        );
        let expected = [
            &source[..3_983],
            &source[3_909..3_919],
            b"\x10\0to_larp_settings",
            &source[3_932..3_958],
            b"\x14\0\0\0larp_settings_event\0",
            &source[3_975..3_983],
            &source[3_983..10_323],
            &source[8_026..8_044],
            b"\x14\0\0\0larp_settings_event\0",
            &source[8_063..8_111],
            b"\x13\0\0\0LARP_OPEN_SETTINGS\0",
            &source[8_125..8_187],
            &source[5_436..5_454],
            b"\x04\0next",
            &source[5_460..5_540],
            &[0xff; 4],
            &source[10_323..],
        ]
        .concat();
        assert_eq!(flow(&source).as_slice(), expected.as_slice());
    }

    #[test]
    fn matching_prefix_does_not_bypass_the_full_hash() {
        // Both digests describe the same synthetic input, not a title resource.
        let mut source = fixture(10_614, &[]);
        let prefix = blake3::hash(&source[..PREFIX_LEN]);
        let resource = Resource {
            prefix: Box::leak(prefix.to_hex().to_string().into_boxed_str()),
            original: Box::leak(blake3::hash(&source).to_hex().to_string().into_boxed_str()),
            size: source.len(),
            edit: |_| vec![1],
            patched: OnceLock::new(),
        };
        assert!(resource.matches(prefix));
        assert_eq!(resource.patch(&source), Some(vec![1]));

        *source.last_mut().unwrap() ^= 1;
        assert_eq!(source.len(), resource.size);
        assert!(resource.matches(blake3::hash(&source[..PREFIX_LEN])));
        assert_eq!(resource.patch(&source), None);
    }
}
