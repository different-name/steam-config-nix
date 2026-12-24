use std::fs;
use std::path::Path;

use crate::formats;
use crate::fsutil;
use crate::spec::Location;

pub fn apply(location: &Location, name: &str, root: &Path, originals: &Path) -> Vec<String> {
    let mut failures = Vec::new();
    for entry in &location.write_default {
        let dest = root.join(&entry.target);
        if fsutil::exists(&dest) {
            continue;
        }
        let mode = entry.executable.map(|x| if x { 0o755 } else { 0o644 });
        let done = dest
            .parent()
            .map(fs::create_dir_all)
            .unwrap_or(Ok(()))
            .and_then(|_| fsutil::copy_tree(&entry.source, &dest, mode));
        match done {
            Ok(()) => crate::log(format!("{name}/{}: written", entry.target)),
            Err(e) => failures.push(format!("{name}/{}: {e}", entry.target)),
        }
    }
    for entry in &location.write_keys {
        let dest = root.join(&entry.target);
        let existing = match fs::read(&dest) {
            Ok(bytes) => Some(bytes),
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => None,
            Err(e) => {
                failures.push(format!("{name}/{}: {e}", entry.target));
                continue;
            }
        };
        if existing.is_none() && !entry.create_if_missing {
            crate::log(format!(
                "{name}/{}: not there yet, skipping it",
                entry.target
            ));
            continue;
        }
        let original = originals.join(&entry.target);
        if let Some(bytes) = &existing {
            if !fsutil::exists(&original) {
                let kept = original
                    .parent()
                    .map(fs::create_dir_all)
                    .unwrap_or(Ok(()))
                    .and_then(|_| fsutil::write_atomic(&original, bytes, &dest));
                if let Err(e) = kept {
                    failures.push(format!(
                        "{name}/{}: keeping the original failed: {e}, the file was not changed",
                        entry.target
                    ));
                    continue;
                }
            }
        }
        let before = existing.unwrap_or_default();
        let after = match formats::apply(&entry.format, &entry.content, &before) {
            Ok(bytes) => bytes,
            Err(e) => {
                failures.push(format!(
                    "{name}/{}: {e}, the file was not changed",
                    entry.target
                ));
                continue;
            }
        };
        if after == before {
            continue;
        }
        let real = fsutil::resolve(&dest);
        let written = real
            .parent()
            .map(fs::create_dir_all)
            .unwrap_or(Ok(()))
            .and_then(|_| fsutil::write_atomic(&real, &after, &real));
        match written {
            Ok(()) => crate::log(format!("{name}/{}: keys set", entry.target)),
            Err(e) => failures.push(format!("{name}/{}: {e}", entry.target)),
        }
    }
    failures
}

#[cfg(test)]
mod tests {
    use super::apply;
    use crate::spec::Location;
    use serde_json::json;
    use std::fs;
    use std::os::unix::fs::PermissionsExt;
    use std::path::PathBuf;

    fn temp(name: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!("scn-write-{name}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    fn keys(target: &str) -> Location {
        serde_json::from_value(json!({
            "writeKeys": [{
                "target": target,
                "format": "ini",
                "content": {"Display": {"Width": 1920}},
            }],
        }))
        .unwrap()
    }

    #[test]
    fn keeps_the_mode_and_leaves_only_the_target() {
        let dir = temp("mode");
        let root = dir.join("game");
        fs::create_dir_all(&root).unwrap();
        let target = root.join("Engine.ini");
        fs::write(&target, "[Display]\nWidth=800\n").unwrap();
        fs::set_permissions(&target, fs::Permissions::from_mode(0o600)).unwrap();
        let failures = apply(&keys("Engine.ini"), "game", &root, &dir.join("originals"));
        assert!(failures.is_empty(), "{failures:?}");
        assert!(fs::read_to_string(&target).unwrap().contains("Width=1920"));
        assert_eq!(
            fs::metadata(&target).unwrap().permissions().mode() & 0o777,
            0o600
        );
        let original = fs::metadata(dir.join("originals/Engine.ini")).unwrap();
        assert_eq!(original.permissions().mode() & 0o777, 0o600);
        let left: Vec<_> = fs::read_dir(&root)
            .unwrap()
            .flatten()
            .map(|e| e.file_name())
            .collect();
        assert_eq!(left, vec![std::ffi::OsString::from("Engine.ini")]);
        fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn a_symlinked_target_is_edited_where_it_points() {
        let dir = temp("link");
        let root = dir.join("game");
        let real = dir.join("dotfiles/Engine.ini");
        fs::create_dir_all(&root).unwrap();
        fs::create_dir_all(real.parent().unwrap()).unwrap();
        fs::write(&real, "[Display]\nWidth=800\n").unwrap();
        std::os::unix::fs::symlink(&real, root.join("Engine.ini")).unwrap();
        let failures = apply(&keys("Engine.ini"), "game", &root, &dir.join("originals"));
        assert!(failures.is_empty(), "{failures:?}");
        assert!(
            fs::symlink_metadata(root.join("Engine.ini"))
                .unwrap()
                .file_type()
                .is_symlink()
        );
        assert!(fs::read_to_string(&real).unwrap().contains("Width=1920"));
        fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn a_symlink_to_a_read_only_file_is_a_failure_not_a_copy() {
        let dir = temp("readonly");
        let root = dir.join("game");
        let store = dir.join("store");
        fs::create_dir_all(&root).unwrap();
        fs::create_dir_all(&store).unwrap();
        let real = store.join("Engine.ini");
        fs::write(&real, "[Display]\nWidth=800\n").unwrap();
        fs::set_permissions(&store, fs::Permissions::from_mode(0o555)).unwrap();
        std::os::unix::fs::symlink(&real, root.join("Engine.ini")).unwrap();
        let failures = apply(&keys("Engine.ini"), "game", &root, &dir.join("originals"));
        fs::set_permissions(&store, fs::Permissions::from_mode(0o755)).unwrap();
        assert_eq!(failures.len(), 1, "{failures:?}");
        assert!(
            fs::symlink_metadata(root.join("Engine.ini"))
                .unwrap()
                .file_type()
                .is_symlink()
        );
        assert_eq!(fs::read_to_string(&real).unwrap(), "[Display]\nWidth=800\n");
        fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn a_dangling_chain_of_links_is_kept() {
        let dir = temp("chain");
        let root = dir.join("game");
        fs::create_dir_all(&root).unwrap();
        std::os::unix::fs::symlink("../second", root.join("Engine.ini")).unwrap();
        std::os::unix::fs::symlink("third", dir.join("second")).unwrap();
        let mut location = keys("Engine.ini");
        location.write_keys[0].create_if_missing = true;
        let failures = apply(&location, "game", &root, &dir.join("originals"));
        assert!(failures.is_empty(), "{failures:?}");
        assert!(dir.join("second").is_symlink());
        assert!(
            fs::read_to_string(dir.join("third"))
                .unwrap()
                .contains("Width=1920")
        );
        fs::remove_dir_all(&dir).unwrap();
    }
}
