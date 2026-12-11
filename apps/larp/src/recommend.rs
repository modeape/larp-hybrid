//! `larp recommend`: the settings the players' reports say work best on this
//! PC (`larp_hle::settings::recommend`, `docs/recommended-settings.md`),
//! beside what is set now. It prints; only `--apply` writes, and then only
//! the lines printed.

use std::path::{Path, PathBuf};

use anyhow::{Context, Result};
use larp_hle::settings::recommend::{self, Place};

/// The title's `settings.ini`: by the title's executable (its folder's
/// `MicrosoftGame.config` names the title), else the game folder's
/// (`LARP_GAME_DIR`), else the one title folder there is under the data
/// folder.
fn settings_file(exe: Option<&Path>) -> Result<PathBuf> {
    let cfg = larp_core::Config::load()?;
    let dir = match exe {
        Some(exe) if exe.is_dir() => Some(exe.to_owned()),
        Some(exe) => exe.parent().map(Path::to_owned),
        None => cfg.game_dir.clone(),
    };
    if let Some(manifest) = dir.and_then(|d| std::fs::read_to_string(d.join("MicrosoftGame.config")).ok()) {
        let title = larp_hle::runtime::Title::from_manifest(&manifest);
        return Ok(cfg.data_dir.join(format!("{:08X}", title.id)).join("settings.ini"));
    }
    let mut titles: Vec<PathBuf> = std::fs::read_dir(&cfg.data_dir)
        .map(|entries| {
            entries
                .flatten()
                .map(|e| e.path())
                .filter(|p| p.is_dir() && p.file_name().is_some_and(|n| n.len() == 8 && n.to_string_lossy().chars().all(|c| c.is_ascii_hexdigit())))
                .collect()
        })
        .unwrap_or_default();
    match (titles.pop(), titles.is_empty()) {
        (Some(one), true) => Ok(one.join("settings.ini")),
        _ => anyhow::bail!("no title found: give the title's executable (`larp recommend <game exe>`) or set LARP_GAME_DIR"),
    }
}

fn cpu_line(name: Option<&str>) -> Option<String> {
    let name = name?.trim();
    (!name.is_empty()).then(|| format!("cpu            {name}"))
}

pub fn run(exe: Option<&Path>, apply: bool, heap: Option<Option<u32>>) -> Result<()> {
    let hw = recommend::hardware();
    let proposal = recommend::propose(hw, heap);
    println!("this PC        {}", recommend::hardware_line(hw));
    if let Some(line) = cpu_line(crate::header::cpu_name().as_deref()) {
        println!("{line}");
    }
    println!("class          {:?}, {:?}", proposal.family, proposal.tier);
    let settings = settings_file(exe);
    let changes = match &settings {
        Ok(path) => {
            println!("settings       {}", path.display());
            recommend::changes(&proposal, &recommend::current_in_files(path))
        }
        // Without the title's files: against a new install's (nothing set).
        Err(e) => {
            println!("settings       not found ({e}); shown against a new install");
            recommend::changes(&proposal, &|place: Place, key: &str| if place == Place::Menu && key == "console" { "series-x".to_owned() } else { String::new() })
        }
    };
    if changes.is_empty() {
        println!("\nNothing to change: the settings match the recommendation for this PC.");
    } else {
        println!("\nRecommended (now -> recommended):");
    }
    for c in &changes {
        println!("  {} : {} -> {}", c.line.key, c.from, c.line.value);
        println!("      {}", larp_core::i18n::text(c.line.why));
        println!("      [{}]", c.line.evidence);
        if c.line.key == "console" {
            println!("      (the series-s.cmd and series-x.cmd launchers name the console themselves: start {}.cmd)", c.line.value);
        }
    }
    if !proposal.advice.is_empty() {
        println!("\n{}", larp_core::i18n::text("recommend.advice"));
        for a in &proposal.advice {
            println!("  - {}", a.text());
        }
    }
    if !apply {
        if !changes.is_empty() {
            println!("\nNothing was changed. `larp recommend --apply` writes these lines; F10 has the same under \"{}\".", larp_core::i18n::text("recommend.row.label"));
        }
        return Ok(());
    }
    let path = settings?;
    let n = recommend::apply_to_files(&path, &changes).with_context(|| format!("writing {}", path.display()))?;
    println!("\n{n} written to {} and the menu's file beside it. A variable or launcher option that sets the same thing still goes first.", path.display());
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::cpu_line;

    #[test]
    fn recommend_names_the_processor_when_available() {
        let model = "Intel(R) Core(TM) Ultra 7 258V";
        assert_eq!(
            cpu_line(Some(model)).as_deref(),
            Some("cpu            Intel(R) Core(TM) Ultra 7 258V")
        );
        assert_eq!(cpu_line(Some("   ")), None);
        assert_eq!(cpu_line(None), None);
    }
}
