use std::collections::{BTreeMap, BTreeSet};
use std::fs;
use std::io::{self, BufReader, Read};
use std::path::{Component, Path, PathBuf};

use serde::de::DeserializeOwned;
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};

use crate::fileio::write_atomic;
use crate::log;
use crate::managed::holds;
use crate::record::{KeyEntry, Record};
use crate::state::State;
use crate::steam::{find_app_manifest, install_dir};
use crate::writers::{config_vdf, localconfig, read_tree};

#[derive(Deserialize)]
struct Key {
    file: String,
    path: Vec<String>,
    #[serde(default)]
    guard: Vec<String>,
    value: String,
}

#[derive(Clone, Serialize, Deserialize)]
struct Placed {
    app_id: u32,
    location: String,
    target: String,
    op: String,
    #[serde(default)]
    had_backup: bool,
    source_path: Option<String>,
    // not read, but 0.6 takes a missing one for an unchanged file, if somebody goes back to it
    source_hash: Option<String>,
}

#[derive(Clone, Serialize, Deserialize)]
struct Created {
    app_id: u32,
    location: String,
    target: String,
}

fn read(path: &Path, version: u64) -> Option<Value> {
    let text = match fs::read_to_string(path) {
        Ok(text) => text,
        Err(e) if e.kind() == io::ErrorKind::NotFound => return None,
        Err(e) => return refuse(path, &e.to_string()),
    };
    match serde_json::from_str::<Value>(&text) {
        Ok(raw) if raw["version"] == version => Some(raw),
        Ok(raw) => refuse(
            path,
            &format!("version {} is not supported", raw["version"]),
        ),
        Err(e) => refuse(path, &e.to_string()),
    }
}

fn refuse(path: &Path, why: &str) -> Option<Value> {
    log(format!(
        "could not use {}: {why}, keeping what 0.6 set",
        path.display()
    ));
    None
}

// an entry that does not parse is left out, the others still count
fn entries<T: DeserializeOwned>(raw: &Value, name: &str) -> Vec<T> {
    raw[name]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|e| T::deserialize(e).ok())
        .collect()
}

// 0.6.0 kept its records in steam's directory, the versions after it moved them into ours
fn manifests(steam_dir: &Path, data_dir: &Path, uid: u32) -> Vec<PathBuf> {
    [
        data_dir.join(format!("users/{uid}/manifest.json")),
        steam_dir.join(format!(
            "userdata/{uid}/config/steam-config-nix-manifest.json"
        )),
    ]
    .into_iter()
    .filter(|p| p.exists())
    .collect()
}

// renamed, so that losing our own data directory does not make an old record count again
fn retire(path: &Path) {
    let old = path.with_extension("json.old");
    if let Err(e) = fs::rename(path, &old) {
        log(format!("could not rename {}: {e}", path.display()));
    }
}

pub fn retire_manifests(steam_dir: &Path, data_dir: &Path, users: &[u32]) {
    for uid in users {
        for path in manifests(steam_dir, data_dir, *uid) {
            retire(&path);
        }
    }
}

fn file_id(steam_dir: &Path, uid: u32, file: &str) -> Option<(String, Option<PathBuf>)> {
    match file {
        "config" => Some((
            config_vdf::FILE.into(),
            Some(steam_dir.join("config/config.vdf")),
        )),
        "localconfig" => Some((
            localconfig::file_id(uid),
            Some(steam_dir.join(format!("userdata/{uid}/config/localconfig.vdf"))),
        )),
        _ => {
            let id = file.strip_prefix("appmanifest_")?.parse().ok()?;
            Some((
                crate::writers::appmanifest::file_id(id),
                find_app_manifest(steam_dir, id),
            ))
        }
    }
}

// what 0.6 set counts as unset before it, as long as steam still holds the value 0.6 wrote
pub fn record(steam_dir: &Path, data_dir: &Path, users: &[u32]) -> Record {
    let mut record = Record::default();
    let found = users.iter().flat_map(|uid| {
        let paths = manifests(steam_dir, data_dir, *uid);
        paths.into_iter().map(move |path| (uid, path))
    });
    for (uid, path) in found {
        let Some(raw) = read(&path, 2) else { continue };
        for key in entries::<Key>(&raw, "managed_keys") {
            let Some((file, path)) = file_id(steam_dir, *uid, &key.file) else {
                continue;
            };
            let entry = KeyEntry {
                file,
                path: key.path,
                guard: key.guard,
                ours: key.value,
                prior: Value::Null,
            };
            let known = record
                .keys
                .iter()
                .any(|k| k.file == entry.file && k.path == entry.path);
            // a file that is not there now, like one on a drive that is away, is compared once it is
            let unchanged = path
                .and_then(|p| read_tree(&p).ok().flatten())
                .is_none_or(|(_, tree)| holds(&tree, &entry));
            if unchanged && !known {
                record.keys.push(entry);
            }
        }
        let shortcuts: Vec<u32> = entries(&raw, "shortcuts");
        if !shortcuts.is_empty() {
            let known = record.shortcuts.entry(uid.to_string()).or_default();
            known.extend(shortcuts);
        }
        if let Ok(grid) = BTreeMap::<String, String>::deserialize(&raw["grid_art"]) {
            let known = record.grid.entry(uid.to_string()).or_default();
            known.extend(grid);
        }
    }
    record
}

// puts back the files 0.6 placed or removed, and keeps what it could not do for the next run
pub fn undo_files(state: &State, steam_dir: &Path, data_dir: &Path, in_game: bool) {
    let config = steam_dir.join("config");
    for (path, backups, prefix) in [
        // after 0.6.0 a prefix could be moved, and the record does not say where to
        (data_dir.join("files.json"), data_dir.join("backups"), false),
        (
            config.join("steam-config-nix-files.json"),
            config.join("steam-config-nix-backups"),
            true,
        ),
    ] {
        undo_record(state, steam_dir, &path, &backups, prefix, in_game);
    }
}

fn undo_record(
    state: &State,
    steam_dir: &Path,
    path: &Path,
    backups: &Path,
    prefix: bool,
    in_game: bool,
) {
    let Some(raw) = read(path, 1) else {
        return;
    };
    let known = |location: &str| prefix || location != "prefix";
    let mut placed: Vec<Placed> = entries(&raw, "files");
    // a patched file stays, as the game has been writing to it since the backup was made
    placed.retain(|e| known(&e.location) && e.op != "patch" && !seeded(state, e));
    let mut created: Vec<Created> = entries(&raw, "dirs");
    created.retain(|e| known(&e.location));
    if !(placed.is_empty() && created.is_empty()) && in_game {
        log("a game is running, leaving the files 0.6 placed for the next run");
        return;
    }

    let mut missing = BTreeSet::new();
    let mut left = Vec::new();
    for entry in placed {
        let Some(root) = root_of(steam_dir, entry.app_id, &entry.location) else {
            missing.insert(entry.app_id);
            left.push(entry);
            continue;
        };
        if !inside(&entry.target) {
            continue;
        }
        let target = root.join(&entry.target);
        let backup = backups
            .join(entry.app_id.to_string())
            .join(&entry.location)
            .join(&entry.target);
        if let Err(e) = entry.undo(&target, &backup) {
            log(format!(
                "could not undo what 0.6 did to {}: {e}",
                target.display()
            ));
            left.push(entry);
        }
    }
    for id in missing {
        log(format!(
            "app {id} was not found, keeping the files 0.6 placed"
        ));
    }

    let mut dirs_left = Vec::new();
    created.sort_by_key(|d| std::cmp::Reverse(Path::new(&d.target).components().count()));
    for dir in created {
        match root_of(steam_dir, dir.app_id, &dir.location) {
            Some(root) if inside(&dir.target) => {
                let _ = fs::remove_dir(root.join(&dir.target));
            }
            Some(_) => {}
            None => dirs_left.push(dir),
        }
    }

    if left.is_empty() && dirs_left.is_empty() {
        return retire(path);
    }
    let rest = json!({"version": 1, "files": left, "dirs": dirs_left});
    if let Err(e) = write_atomic(path, rest.to_string().as_bytes()) {
        log(format!("could not write {}: {e}", path.display()));
    }
}

impl Placed {
    fn undo(&self, target: &Path, backup: &Path) -> io::Result<()> {
        let kept = fs::symlink_metadata(backup).is_ok();
        // without the original, removing ours would leave the game with nothing
        if self.had_backup && !kept {
            return Ok(());
        }
        match self.op.as_str() {
            "place" => {
                let source = Path::new(self.source_path.as_deref().unwrap_or_default());
                if target.is_file() && !source.exists() {
                    log(format!(
                        "cannot tell if {} is still the file 0.6 placed, keeping it",
                        target.display()
                    ));
                }
                if !same_file(target, source) {
                    return Ok(());
                }
                if self.had_backup {
                    return put_back(backup, target);
                }
                fs::remove_file(target)
            }
            "remove" if self.had_backup && fs::symlink_metadata(target).is_err() => {
                put_back(backup, target)
            }
            _ => Ok(()),
        }
    }
}

// the launch step writes no directory that is there, so a seeded one has to stay whole
fn seeded(state: &State, entry: &Placed) -> bool {
    let names = |path: &str| -> Vec<String> {
        let parts = path.split('/').filter(|p| !p.is_empty() && *p != ".");
        parts.map(str::to_string).collect()
    };
    let target = names(&entry.target);
    // 0.6 kept no backup for a seeded file, as it wrote one only where there was none
    if entry.op != "place" || entry.had_backup {
        return false;
    }
    state
        .apps
        .get(&entry.app_id)
        .and_then(|app| app.write_default.get(&entry.location))
        .is_some_and(|seeds| seeds.iter().any(|seed| target.starts_with(&names(seed))))
}

fn inside(target: &str) -> bool {
    Path::new(target)
        .components()
        .all(|c| matches!(c, Component::Normal(_) | Component::CurDir))
}

fn root_of(steam_dir: &Path, app_id: u32, location: &str) -> Option<PathBuf> {
    let manifest = find_app_manifest(steam_dir, app_id)?;
    let root = match location {
        "game" => install_dir(&manifest)?,
        "prefix" => manifest.parent()?.join(format!("compatdata/{app_id}/pfx")),
        _ => return None,
    };
    root.is_dir().then_some(root)
}

fn same_file(target: &Path, source: &Path) -> bool {
    let same = || -> io::Result<bool> {
        let meta = fs::symlink_metadata(target)?;
        if !meta.is_file() || meta.len() != fs::metadata(source)?.len() {
            return Ok(false);
        }
        let mut ours = BufReader::new(fs::File::open(target)?).bytes();
        let mut theirs = BufReader::new(fs::File::open(source)?).bytes();
        loop {
            match (ours.next().transpose()?, theirs.next().transpose()?) {
                (None, None) => return Ok(true),
                (a, b) if a != b => return Ok(false),
                _ => {}
            }
        }
    };
    same().unwrap_or(false)
}

// the backup can be on another disk than the game, where a rename is refused
fn put_back(backup: &Path, target: &Path) -> io::Result<()> {
    let name = target
        .file_name()
        .ok_or_else(|| io::Error::new(io::ErrorKind::InvalidInput, "path has no file name"))?;
    if let Some(dir) = target.parent() {
        fs::create_dir_all(dir)?;
    }
    let tmp = target.with_file_name(format!(".{}.scn-tmp", name.to_string_lossy()));
    let _ = fs::remove_file(&tmp);
    let copied = match fs::read_link(backup) {
        Ok(link) => std::os::unix::fs::symlink(link, &tmp),
        Err(_) => fs::copy(backup, &tmp).and_then(|_| fs::File::open(&tmp)?.sync_all()),
    };
    if let Err(e) = copied.and_then(|_| fs::rename(&tmp, target)) {
        let _ = fs::remove_file(&tmp);
        return Err(e);
    }
    let _ = fs::remove_file(backup);
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::{record, retire_manifests, undo_files};
    use crate::writers::testing::{state, temp, write};
    use serde_json::{Value, json};
    use std::fs;
    use std::path::{Path, PathBuf};

    const CONFIG: &str = "\"InstallConfigStore\"\n{\n\t\"Software\"\n\t{\n\t\t\"Valve\"\n\t\t{\n\t\t\t\"Steam\"\n\t\t\t{\n\t\t\t\t\"CompatToolMapping\"\n\t\t\t\t{\n\t\t\t\t\t\"620\"\n\t\t\t\t\t{\n\t\t\t\t\t\t\"name\"\t\t\"proton_9\"\n\t\t\t\t\t}\n\t\t\t\t\t\"500\"\n\t\t\t\t\t{\n\t\t\t\t\t\t\"name\"\t\t\"picked_since\"\n\t\t\t\t\t}\n\t\t\t\t}\n\t\t\t}\n\t\t}\n\t}\n}\n";
    const LOCALCONFIG: &str = "\"UserLocalConfigStore\"\n{\n\t\"system\"\n\t{\n\t\t\"displayratesasbits\"\t\t\"1\"\n\t}\n}\n";
    const MANIFEST: &str = "\"AppState\"\n{\n\t\"installdir\"\t\t\"Portal 2\"\n\t\"UserConfig\"\n\t{\n\t\t\"language\"\t\t\"german\"\n\t}\n}\n";

    fn mapping(id: &str, tool: &str) -> Value {
        json!({
            "file": "config",
            "path": ["InstallConfigStore", "Software", "Valve", "Steam", "CompatToolMapping", id],
            "guard": ["name"],
            "value": tool,
        })
    }

    fn manifest() -> Value {
        json!({
            "version": 2,
            "managed_keys": [
                mapping("620", "proton_9"),
                mapping("500", "proton_8"),
                {"file": "config"},
                {
                    "file": "appmanifest_620",
                    "path": ["AppState", "UserConfig", "language"],
                    "guard": [],
                    "value": "german",
                },
                {
                    "file": "localconfig",
                    "path": ["UserLocalConfigStore", "system", "displayratesasbits"],
                    "guard": [],
                    "value": "1",
                },
            ],
            "shortcuts": [4132570534u32],
            "grid_art": {"620p.png": "/nix/store/c.png"},
        })
    }

    fn placed(target: &str, op: &str, had_backup: bool, source: Option<&Path>) -> Value {
        json!({
            "app_id": 620,
            "location": "game",
            "target": target,
            "op": op,
            "source_hash": null,
            "had_backup": had_backup,
            "source_path": source,
        })
    }

    struct Fixture {
        steam: PathBuf,
        data: PathBuf,
        game: PathBuf,
    }

    fn fixture(name: &str) -> Fixture {
        let root = temp(&format!("legacy-{name}"));
        let steam = root.join("steam");
        write(&steam.join("config/config.vdf"), CONFIG);
        for uid in [1, 2] {
            write(
                &steam.join(format!("userdata/{uid}/config/localconfig.vdf")),
                LOCALCONFIG,
            );
        }
        write(&steam.join("steamapps/appmanifest_620.acf"), MANIFEST);
        let game = steam.join("steamapps/common/Portal 2");
        fs::create_dir_all(&game).unwrap();
        Fixture {
            steam,
            data: root.join("data"),
            game,
        }
    }

    fn files_of(record: &super::Record) -> Vec<&str> {
        record.keys.iter().map(|k| k.file.as_str()).collect()
    }

    #[test]
    fn what_steam_still_holds_counts_as_unset_before() {
        for moved in [false, true] {
            let f = fixture(&format!("record-{moved}"));
            for uid in [1, 2] {
                let path = match moved {
                    true => f.data.join(format!("users/{uid}/manifest.json")),
                    false => f.steam.join(format!(
                        "userdata/{uid}/config/steam-config-nix-manifest.json"
                    )),
                };
                write(&path, &manifest().to_string());
            }
            let record = record(&f.steam, &f.data, &[1, 2, 3]);
            assert_eq!(
                files_of(&record),
                [
                    "config",
                    "appmanifest:620",
                    "localconfig:1",
                    "localconfig:2"
                ]
            );
            assert!(record.keys.iter().all(|k| k.prior == Value::Null));
            assert_eq!(record.keys[0].path.last().unwrap(), "620");
            assert_eq!(record.shortcuts_for(2), vec![4132570534]);
            assert_eq!(record.grid_for(1)["620p.png"], "/nix/store/c.png");
            assert!(record.shortcuts_for(3).is_empty());
        }
    }

    #[test]
    fn a_record_that_cannot_be_read_is_left_out() {
        let f = fixture("broken");
        let path = |uid: u32| {
            f.steam.join(format!(
                "userdata/{uid}/config/steam-config-nix-manifest.json"
            ))
        };
        write(&path(1), &manifest().to_string()[..200]);
        write(&path(2), r#"{"version": 9, "shortcuts": [1]}"#);
        write(
            &f.steam.join("config/steam-config-nix-files.json"),
            r#"{"version": 1, "files": ["#,
        );
        let record = record(&f.steam, &f.data, &[1, 2]);
        assert!(record.keys.is_empty() && record.shortcuts.is_empty());
        undo_files(&state(""), &f.steam, &f.data, false);
        assert!(f.steam.join("config/steam-config-nix-files.json").exists());
    }

    #[test]
    fn placed_and_removed_files_are_undone_unless_changed_since() {
        for moved in [false, true] {
            let f = fixture(&format!("files-{moved}"));
            let source = f.data.join("source.cfg");
            write(&source, "ours");
            let (record, backups) = match moved {
                true => (f.data.join("files.json"), f.data.join("backups")),
                false => (
                    f.steam.join("config/steam-config-nix-files.json"),
                    f.steam.join("config/steam-config-nix-backups"),
                ),
            };
            let kept = backups.join("620/game");
            for name in ["over.cfg", "edited.cfg", "gone.bik", "back.bik", "set.ini"] {
                write(&kept.join(name), "original");
            }
            write(&f.game.join("over.cfg"), "ours");
            write(&f.game.join("edited.cfg"), "mine");
            write(&f.game.join("new/sub/new.cfg"), "ours");
            write(&f.game.join("lost.cfg"), "ours");
            write(&f.game.join("back.bik"), "again");
            write(&f.game.join("set.ini"), "patched");
            write(&f.steam.join("outside.cfg"), "ours");
            write(
                &record,
                &json!({
                    "version": 1,
                    "files": [
                        placed("over.cfg", "place", true, Some(&source)),
                        placed("edited.cfg", "place", true, Some(&source)),
                        placed("new/sub/new.cfg", "place", false, Some(&source)),
                        placed("lost.cfg", "place", true, Some(&source)),
                        placed("../../../outside.cfg", "place", false, Some(&source)),
                        placed("gone.bik", "remove", true, None),
                        placed("back.bik", "remove", true, None),
                        placed("set.ini", "patch", true, None),
                    ],
                    "dirs": [
                        {"app_id": 620, "location": "game", "target": "new"},
                        {"app_id": 620, "location": "game", "target": "new/sub"},
                    ],
                })
                .to_string(),
            );
            undo_files(&state(""), &f.steam, &f.data, true);
            assert!(record.exists() && f.game.join("new/sub/new.cfg").exists());
            for _ in 0..2 {
                undo_files(&state(""), &f.steam, &f.data, false);
                assert!(!record.exists());
                let text = |name: &str| fs::read_to_string(f.game.join(name)).ok();
                assert_eq!(text("over.cfg").as_deref(), Some("original"));
                assert_eq!(text("edited.cfg").as_deref(), Some("mine"));
                assert_eq!(text("lost.cfg").as_deref(), Some("ours"));
                assert_eq!(text("gone.bik").as_deref(), Some("original"));
                assert_eq!(text("back.bik").as_deref(), Some("again"));
                assert_eq!(text("set.ini").as_deref(), Some("patched"));
                assert!(!f.game.join("new").exists());
                assert!(f.steam.join("outside.cfg").exists());
                assert!(kept.join("edited.cfg").exists());
                assert!(!kept.join("over.cfg").exists());
            }
        }
    }

    #[test]
    fn files_in_a_prefix_that_may_have_moved_are_left_alone() {
        let f = fixture("prefix");
        let source = f.data.join("source.cfg");
        write(&source, "ours");
        let prefix = f.steam.join("steamapps/compatdata/620/pfx");
        let mut entry = placed("drive_c/a.cfg", "place", false, Some(&source));
        entry["location"] = "prefix".into();
        let text = json!({"version": 1, "files": [entry], "dirs": []}).to_string();
        write(&prefix.join("drive_c/a.cfg"), "ours");
        write(&f.data.join("files.json"), &text);
        undo_files(&state(""), &f.steam, &f.data, false);
        assert!(prefix.join("drive_c/a.cfg").exists());
        assert!(!f.data.join("files.json").exists());
        write(&f.steam.join("config/steam-config-nix-files.json"), &text);
        undo_files(&state(""), &f.steam, &f.data, false);
        assert!(!prefix.join("drive_c/a.cfg").exists());
    }

    #[test]
    fn a_library_that_is_away_is_caught_up_with_later() {
        let f = fixture("away");
        let source = f.data.join("source.cfg");
        write(&source, "ours");
        write(&f.game.join("a.cfg"), "ours");
        let old = f.steam.join("config/steam-config-nix-files.json");
        let mut entry = placed("a.cfg", "place", false, Some(&source));
        entry["source_hash"] = "abc".into();
        let entries = [entry];
        write(
            &old,
            &json!({"version": 1, "files": entries, "dirs": []}).to_string(),
        );
        write(
            &f.steam
                .join("userdata/1/config/steam-config-nix-manifest.json"),
            &manifest().to_string(),
        );
        let app = f.steam.join("steamapps/appmanifest_620.acf");
        let away = f.data.join("away.acf");
        fs::rename(&app, &away).unwrap();
        let record = record(&f.steam, &f.data, &[1]);
        assert!(files_of(&record).contains(&"appmanifest:620"));
        undo_files(&state(""), &f.steam, &f.data, false);
        assert!(f.game.join("a.cfg").exists());
        let rest: Value = serde_json::from_str(&fs::read_to_string(&old).unwrap()).unwrap();
        assert_eq!(rest["files"][0], entries[0]);
        fs::rename(&away, &app).unwrap();
        undo_files(&state(""), &f.steam, &f.data, false);
        assert!(!f.game.join("a.cfg").exists() && !old.exists());
    }

    #[test]
    fn a_retired_record_is_not_read_again() {
        let f = fixture("retired");
        let old = f
            .steam
            .join("userdata/1/config/steam-config-nix-manifest.json");
        write(&old, &manifest().to_string());
        assert!(!record(&f.steam, &f.data, &[1]).keys.is_empty());
        write(
            &f.data.join("users/1/manifest.json"),
            r#"{"version": 2, "shortcuts": [7]}"#,
        );
        assert_eq!(
            record(&f.steam, &f.data, &[1]).shortcuts_for(1),
            [7, 4132570534]
        );
        retire_manifests(&f.steam, &f.data, &[1]);
        assert!(!old.exists() && old.with_extension("json.old").exists());
        assert!(record(&f.steam, &f.data, &[1]).keys.is_empty());
    }

    #[test]
    fn files_seeded_by_directory_stay_while_write_default_names_it() {
        let f = fixture("seeded");
        let source = f.data.join("source.cfg");
        write(&source, "ours");
        for name in ["cfg/a.cfg", "cfg/sub/b.cfg", "cfgs.cfg"] {
            write(&f.game.join(name), "ours");
        }
        write(&f.game.join("cfg/edited.cfg"), "mine");
        let mut entries = ["./cfg/a.cfg", "cfg/sub/b.cfg", "cfg/edited.cfg", "cfgs.cfg"]
            .map(|name| placed(name, "place", false, Some(&source)))
            .to_vec();
        entries.push(placed("cfg/gone.cfg", "remove", true, None));
        write(
            &f.steam.join("config/steam-config-nix-files.json"),
            &json!({"version": 1, "files": entries, "dirs": []}).to_string(),
        );
        let backups = f.steam.join("config/steam-config-nix-backups/620/game");
        write(&backups.join("cfg/gone.cfg"), "original");
        let state = state(r#""apps": {"620": {"writeDefault": {"game": ["cfg"]}}}"#);
        undo_files(&state, &f.steam, &f.data, false);
        assert!(f.game.join("cfg/a.cfg").exists());
        assert!(f.game.join("cfg/sub/b.cfg").exists());
        assert!(!f.game.join("cfgs.cfg").exists());
        assert!(f.game.join("cfg/gone.cfg").exists());
    }
}
