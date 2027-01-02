use std::collections::BTreeMap;
use std::ffi::{OsStr, OsString};
use std::os::unix::ffi::{OsStrExt, OsStringExt};
use std::process::Command;

use crate::notify::log;

pub const PRELOAD: &str = "LD_PRELOAD";
pub const OVERLAY_LAYER: &str = "ENABLE_VK_LAYER_VALVE_steam_overlay_1";
pub const OVERLAY_LIB: &str = "gameoverlayrenderer.so";
pub const OVERLAY_SOURCE: &str = "overlay";

pub struct Entry {
    pub name: OsString,
    pub value: Option<OsString>,
    pub source: &'static str,
}

#[derive(Default)]
pub struct EnvPlan {
    base: Option<Vec<(OsString, OsString)>>,
    pub entries: Vec<Entry>,
}

pub fn valid_name(name: &OsStr) -> bool {
    let bytes = name.as_bytes();
    !bytes.is_empty() && !bytes.contains(&b'=') && !bytes.contains(&0)
}

impl EnvPlan {
    pub fn with_base(base: Vec<(OsString, OsString)>) -> Self {
        EnvPlan {
            base: Some(base),
            entries: Vec::new(),
        }
    }

    pub fn push(
        &mut self,
        name: impl Into<OsString>,
        value: Option<OsString>,
        source: &'static str,
    ) {
        let name = name.into();
        if !valid_name(&name) {
            log(format!(
                "{source}: {:?} is not a valid variable name, skipping it",
                name.to_string_lossy()
            ));
            return;
        }
        if value.as_ref().is_some_and(|v| v.as_bytes().contains(&0)) {
            log(format!(
                "{source}: the value of {} contains a NUL byte, skipping it",
                name.to_string_lossy()
            ));
            return;
        }
        self.entries.push(Entry {
            name,
            value,
            source,
        });
    }

    pub fn set(&mut self, name: &str, value: impl Into<OsString>, source: &'static str) {
        self.push(name, Some(value.into()), source);
    }

    pub fn extend(&mut self, env: &BTreeMap<String, Option<String>>, source: &'static str) {
        for (name, value) in env {
            self.push(name, value.as_ref().map(OsString::from), source);
        }
    }

    pub fn get(&self, name: &str) -> Option<OsString> {
        if let Some(entry) = self.entries.iter().rev().find(|e| e.name == name) {
            return entry.value.clone();
        }
        match &self.base {
            Some(base) => base
                .iter()
                .rev()
                .find(|(n, _)| n == name)
                .map(|(_, v)| v.clone()),
            None => std::env::var_os(name),
        }
    }

    pub fn apply<'a>(&self, cmd: &'a mut Command) -> &'a mut Command {
        if let Some(base) = &self.base {
            cmd.env_clear();
            cmd.envs(base.iter().map(|(n, v)| (n, v)));
        }
        for entry in &self.entries {
            match &entry.value {
                Some(v) => cmd.env(&entry.name, v),
                None => cmd.env_remove(&entry.name),
            };
        }
        cmd
    }
}

fn without_overlay(preload: &OsStr) -> Option<OsString> {
    let kept: Vec<&[u8]> = preload
        .as_bytes()
        .split(|b| matches!(b, b':' | b' '))
        .filter(|e| !e.is_empty())
        .filter(|e| e.rsplit(|b| *b == b'/').next() != Some(OVERLAY_LIB.as_bytes()))
        .collect();
    (!kept.is_empty()).then(|| OsString::from_vec(kept.join(&b':')))
}

pub fn drop_steam_overlay(plan: &mut EnvPlan) {
    let changed = |plan: &EnvPlan, name: &str| plan.entries.iter().any(|e| e.name == name);
    if !changed(plan, PRELOAD) {
        if let Some(preload) = plan.get(PRELOAD) {
            plan.push(PRELOAD, without_overlay(&preload), OVERLAY_SOURCE);
        }
    }
    if !changed(plan, OVERLAY_LAYER) {
        plan.push(OVERLAY_LAYER, None, OVERLAY_SOURCE);
    }
}

pub fn dll_overrides(dlls: &BTreeMap<String, String>) -> Option<String> {
    if dlls.is_empty() {
        return None;
    }
    let parts: Vec<String> = dlls
        .iter()
        .map(|(dll, mode)| {
            let mode = if mode == "disabled" { "" } else { mode };
            format!("{dll}={mode}")
        })
        .collect();
    Some(parts.join(";"))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn map(pairs: &[(&str, Option<&str>)]) -> BTreeMap<String, Option<String>> {
        pairs
            .iter()
            .map(|(k, v)| (k.to_string(), v.map(str::to_string)))
            .collect()
    }

    #[test]
    fn dll_string() {
        let dlls = [("winhttp", "n,b"), ("d3d9", "disabled")]
            .iter()
            .map(|(k, v)| (k.to_string(), v.to_string()))
            .collect();
        assert_eq!(dll_overrides(&dlls).as_deref(), Some("d3d9=;winhttp=n,b"));
        assert_eq!(dll_overrides(&BTreeMap::new()), None);
    }

    #[test]
    fn overlay_leaves_preload() {
        let cases = [
            (
                "/s/ubuntu12_32/gameoverlayrenderer.so:/s/ubuntu12_64/gameoverlayrenderer.so",
                None,
            ),
            (
                ":/s/32/gameoverlayrenderer.so /g/a.so:/s/64/gameoverlayrenderer.so b.so",
                Some("/g/a.so:b.so"),
            ),
            ("gameoverlayrenderer.so", None),
            ("", None),
            (
                "/g/libgameoverlayrenderer.so:/gameoverlayrenderer.so/a.so",
                Some("/g/libgameoverlayrenderer.so:/gameoverlayrenderer.so/a.so"),
            ),
        ];
        for (preload, want) in cases {
            assert_eq!(
                without_overlay(OsStr::new(preload)),
                want.map(OsString::from),
                "{preload:?}"
            );
        }
    }

    #[test]
    fn invalid_names_skipped() {
        let mut plan = EnvPlan::with_base(Vec::new());
        plan.extend(
            &map(&[
                ("", Some("x")),
                ("A=B", Some("x")),
                ("A\0", Some("x")),
                ("ok-name", Some("1")),
            ]),
            "env",
        );
        let names: Vec<_> = plan.entries.iter().map(|e| e.name.clone()).collect();
        assert_eq!(names, vec![OsString::from("ok-name")]);
    }

    #[test]
    fn get_walks_back_to_base() {
        let mut plan = EnvPlan::with_base(vec![("STEAM_COMPAT_DATA_PATH".into(), "/steam".into())]);
        assert_eq!(plan.get("STEAM_COMPAT_DATA_PATH"), Some("/steam".into()));
        plan.extend(&map(&[("STEAM_COMPAT_DATA_PATH", Some("/env"))]), "env");
        assert_eq!(plan.get("STEAM_COMPAT_DATA_PATH"), Some("/env".into()));
        plan.extend(&map(&[("STEAM_COMPAT_DATA_PATH", None)]), "env");
        assert_eq!(plan.get("STEAM_COMPAT_DATA_PATH"), None);
        assert_eq!(plan.get("MISSING"), None);
    }

    #[test]
    fn apply_reaches_child() {
        let mut plan = EnvPlan::with_base(vec![
            ("KEEP".into(), "k".into()),
            ("DROP".into(), "d".into()),
        ]);
        plan.set("NEW", "n", "env");
        plan.push("DROP", None, "env");
        let mut cmd = Command::new("/bin/sh");
        cmd.args([
            "-c",
            "printf '%s|%s|%s' \"$KEEP\" \"${DROP-unset}\" \"$NEW\"",
        ]);
        let out = plan.apply(&mut cmd).output().unwrap();
        assert_eq!(String::from_utf8_lossy(&out.stdout), "k|unset|n");
    }
}
