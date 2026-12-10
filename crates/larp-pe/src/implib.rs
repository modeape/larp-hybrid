//! COFF import libraries (`.lib`).
//!
//! An umbrella import library tells us which DLL provides each API that a
//! console title may link against. That is the map the runtime needs to
//! decide which of our implementations answers which import.

use object::read::archive::ArchiveFile;
use object::read::coff::{ImportFile, ImportName, ImportType};

use crate::{ImportSymbol, PeError};

/// One `dll!export` pair described by an import library.
#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord)]
pub struct LibImport {
    pub dll: String,
    pub export: ImportSymbol,
    pub kind: LibImportKind,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub enum LibImportKind {
    Code,
    Data,
    Const,
}

/// Result of reading an import library.
#[derive(Debug, Default)]
pub struct ImportLibrary {
    pub imports: Vec<LibImport>,
    /// Members that are not short-format import objects (regular objects,
    /// long-format import descriptors). Reported so nothing is silently lost.
    pub other_members: usize,
}

impl ImportLibrary {
    pub fn parse(data: &[u8]) -> Result<Self, PeError> {
        let archive = ArchiveFile::parse(data)?;
        let mut lib = ImportLibrary::default();
        for member in archive.members() {
            let member = member?;
            match member.data(data) {
                Ok(bytes) => match ImportFile::parse(bytes) {
                    Ok(import) => lib.imports.push(LibImport {
                        dll: String::from_utf8_lossy(import.dll()).into_owned(),
                        export: match import.import() {
                            ImportName::Name(name) => ImportSymbol::Name {
                                hint: 0,
                                name: String::from_utf8_lossy(name).into_owned(),
                            },
                            ImportName::Ordinal(o) => ImportSymbol::Ordinal(o),
                        },
                        kind: match import.import_type() {
                            ImportType::Code => LibImportKind::Code,
                            ImportType::Data => LibImportKind::Data,
                            ImportType::Const => LibImportKind::Const,
                        },
                    }),
                    Err(_) => lib.other_members += 1,
                },
                // A member whose declared size runs past the archive data is
                // malformed, but it must not discard the whole library; count
                // it like any other unreadable member.
                Err(_) => lib.other_members += 1,
            }
        }
        lib.imports.sort();
        lib.imports.dedup();
        Ok(lib)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Standard Unix archive member header: 60 bytes, decimal size at 48..58,
    /// fmag "`\n" at 58..60.
    fn member_header(size: usize) -> [u8; 60] {
        let mut header = [0u8; 60];
        let size_field = format!("{:<10}", size);
        header[48..58].copy_from_slice(size_field.as_bytes());
        header[58] = b'`';
        header[59] = b'\n';
        header
    }

    /// `!<arch>\n` plus one 4-byte junk member that fails `ImportFile::parse`.
    fn junk_archive() -> Vec<u8> {
        let mut data = Vec::new();
        data.extend_from_slice(b"!<arch>\n");
        data.extend_from_slice(&member_header(4));
        data.extend_from_slice(b"junk");
        data
    }

    #[test]
    fn oversized_member_is_counted_not_fatal() {
        let mut data = junk_archive();
        data.extend_from_slice(&member_header(0x100));
        // Header declares 256 bytes but only 8 remain in the file.
        data.extend_from_slice(b"12345678");
        let lib =
            ImportLibrary::parse(&data).expect("oversized member must not fail the whole parse");
        assert!(lib.imports.is_empty());
        assert_eq!(lib.other_members, 2);
    }

    #[test]
    fn single_junk_member_unchanged() {
        let lib = ImportLibrary::parse(&junk_archive()).expect("junk member is parseable");
        assert!(lib.imports.is_empty());
        assert_eq!(lib.other_members, 1);
    }

    #[test]
    fn truncated_trailing_archive_header_is_rejected() {
        let mut data = junk_archive();
        data.push(b'!');

        assert!(ImportLibrary::parse(&data).is_err());
    }

    #[test]
    fn odd_sized_member_padding_keeps_the_next_header_aligned() {
        let mut data = b"!<arch>\n".to_vec();
        data.extend_from_slice(&member_header(3));
        data.extend_from_slice(b"abc\n");
        data.extend_from_slice(&member_header(4));
        data.extend_from_slice(b"junk");

        let lib = ImportLibrary::parse(&data).expect("odd-sized member has one padding byte");
        assert!(lib.imports.is_empty());
        assert_eq!(lib.other_members, 2, "both archive members are visited");
    }
}
