use serde_json::{Map, Value};

const BOM: &[u8] = b"\xef\xbb\xbf";

type Span = (usize, usize);

const MAX_NESTING: usize = 128;

struct Object {
    entries: Vec<(String, Item)>,
    body_end: usize,
}

struct Item {
    start: usize,
    end: usize,
    object: Option<Object>,
}

impl Object {
    fn get(&self, key: &str) -> Option<&Item> {
        self.entries
            .iter()
            .rev()
            .find(|(k, _)| k == key)
            .map(|(_, v)| v)
    }
}

struct Edit {
    start: usize,
    end: usize,
    replacement: Vec<u8>,
}

fn is_space(b: u8) -> bool {
    matches!(b, b' ' | b'\t' | b'\n' | b'\r' | b'\x0b' | b'\x0c')
}

fn is_bare(b: u8) -> bool {
    !is_space(b) && !b",=:[]{}\"/".contains(&b)
}

fn find(text: &[u8], from: usize, needle: &[u8]) -> Option<usize> {
    text.get(from..)?
        .windows(needle.len())
        .position(|w| w == needle)
        .map(|i| from + i)
}

struct Parser<'a> {
    text: &'a [u8],
    position: usize,
    nesting: usize,
}

impl Parser<'_> {
    fn fail<T>(&self, expected: &str) -> Result<T, String> {
        let line = self.text[..self.position]
            .iter()
            .filter(|&&b| b == b'\n')
            .count()
            + 1;
        Err(format!(
            "line {line} of the sjson file: expected {expected}"
        ))
    }

    fn skip_trivia(&mut self) {
        let text = self.text;
        loop {
            let rest = &text[self.position..];
            if rest.first().is_some_and(|&b| is_space(b) || b == b',') {
                self.position += 1;
            } else if rest.starts_with(b"//") {
                self.position = find(text, self.position, b"\n").unwrap_or(text.len());
            } else if rest.starts_with(b"/*") {
                match find(text, self.position + 2, b"*/") {
                    Some(end) => self.position = end + 2,
                    None => return,
                }
            } else {
                return;
            }
        }
    }

    fn next_is(&mut self, byte: u8) -> bool {
        self.skip_trivia();
        self.text.get(self.position) == Some(&byte)
    }

    fn string_end(&self) -> Option<(usize, Option<Span>)> {
        let text = self.text;
        let start = self.position;
        if text[start..].starts_with(b"\"\"\"")
            && let Some(close) = find(text, start + 3, b"\"\"\"")
        {
            return Some((close + 3, Some((start + 3, close))));
        }
        if text.get(start) != Some(&b'"') {
            return None;
        }
        let mut i = start + 1;
        while i < text.len() {
            match text[i] {
                b'\\' if i + 1 < text.len() => i += 2,
                b'\\' => return None,
                b'"' => return Some((i + 1, None)),
                _ => i += 1,
            }
        }
        None
    }

    fn take_string(&mut self) -> Option<(usize, usize, Option<Span>)> {
        self.skip_trivia();
        let start = self.position;
        let (end, raw) = self.string_end()?;
        self.position = end;
        Some((start, end, raw))
    }

    fn take_bare(&mut self) -> Option<Span> {
        self.skip_trivia();
        let start = self.position;
        let len = self.text[start..]
            .iter()
            .take_while(|&&b| is_bare(b))
            .count();
        if len == 0 {
            return None;
        }
        self.position += len;
        Some((start, self.position))
    }

    fn parse_root(&mut self) -> Result<(Object, usize), String> {
        let root = if self.next_is(b'{') {
            (self.parse_braced_object()?, 1)
        } else {
            (self.parse_entries()?, 0)
        };
        self.skip_trivia();
        if self.position != self.text.len() {
            return self.fail("a key or the end of the file");
        }
        Ok(root)
    }

    fn enter(&mut self) -> Result<(), String> {
        self.nesting += 1;
        if self.nesting > MAX_NESTING {
            return self.fail(&format!("no more than {MAX_NESTING} levels of nesting"));
        }
        self.position += 1;
        Ok(())
    }

    fn parse_braced_object(&mut self) -> Result<Object, String> {
        self.enter()?;
        let parsed = self.parse_entries()?;
        if !self.next_is(b'}') {
            return self.fail("a key or '}'");
        }
        self.position += 1;
        self.nesting -= 1;
        Ok(parsed)
    }

    fn parse_entries(&mut self) -> Result<Object, String> {
        let mut entries = Vec::new();
        while let Some(key) = self.parse_key()? {
            self.skip_trivia();
            if !matches!(self.text.get(self.position), Some(b'=' | b':')) {
                return self.fail(&format!("'=' after {key}"));
            }
            self.position += 1;
            entries.push((key, self.parse_value()?));
        }
        Ok(Object {
            entries,
            body_end: self.position,
        })
    }

    fn parse_key(&mut self) -> Result<Option<String>, String> {
        if let Some((start, end, raw)) = self.take_string() {
            return match raw {
                Some((from, to)) => Ok(Some(String::from_utf8_lossy(&self.text[from..to]).into())),
                None => unescape(&self.text[start + 1..end - 1])
                    .map(Some)
                    .or_else(|_| self.fail("a valid quoted key")),
            };
        }
        Ok(self
            .take_bare()
            .map(|(start, end)| String::from_utf8_lossy(&self.text[start..end]).into()))
    }

    fn parse_value(&mut self) -> Result<Item, String> {
        self.skip_trivia();
        let start = self.position;
        let mut object = None;
        if self.next_is(b'{') {
            object = Some(self.parse_braced_object()?);
        } else if self.next_is(b'[') {
            self.skip_array()?;
        } else if self.take_string().is_none() && self.take_bare().is_none() {
            return self.fail("a value");
        }
        Ok(Item {
            start,
            end: self.position,
            object,
        })
    }

    fn skip_array(&mut self) -> Result<(), String> {
        self.enter()?;
        while !self.next_is(b']') {
            self.parse_value()?;
        }
        self.position += 1;
        self.nesting -= 1;
        Ok(())
    }
}

fn unescape(body: &[u8]) -> Result<String, ()> {
    let mut out = Vec::with_capacity(body.len());
    let mut i = 0;
    while i < body.len() {
        if body[i] != b'\\' {
            out.push(body[i]);
            i += 1;
            continue;
        }
        let escaped = *body.get(i + 1).ok_or(())?;
        i += 2;
        let simple = match escaped {
            b'"' => b'"',
            b'\\' => b'\\',
            b'/' => b'/',
            b'b' => b'\x08',
            b'f' => b'\x0c',
            b'n' => b'\n',
            b'r' => b'\r',
            b't' => b'\t',
            b'u' => {
                let unit = |at: usize| {
                    body.get(at..at + 4)
                        .filter(|h| h.iter().all(u8::is_ascii_hexdigit))
                        .and_then(|h| std::str::from_utf8(h).ok())
                        .and_then(|h| u32::from_str_radix(h, 16).ok())
                        .ok_or(())
                };
                let mut code = unit(i)?;
                i += 4;
                if (0xd800..0xdc00).contains(&code) && body[i..].starts_with(b"\\u") {
                    let low = unit(i + 2)?;
                    if (0xdc00..0xe000).contains(&low) {
                        code = 0x10000 + ((code - 0xd800) << 10) + (low - 0xdc00);
                        i += 6;
                    }
                }
                let c = char::from_u32(code).unwrap_or('\u{fffd}');
                out.extend_from_slice(c.to_string().as_bytes());
                continue;
            }
            _ => return Err(()),
        };
        out.push(simple);
    }
    Ok(String::from_utf8_lossy(&out).into())
}

fn is_identifier(key: &str) -> bool {
    let mut chars = key.chars();
    chars
        .next()
        .is_some_and(|c| c.is_ascii_alphabetic() || c == '_')
        && chars.all(|c| c.is_ascii_alphanumeric() || c == '_')
}

fn render_key(key: &str) -> String {
    if is_identifier(key) {
        key.into()
    } else {
        Value::String(key.into()).to_string()
    }
}

fn render_value(value: &Value, depth: usize, newline: &str) -> String {
    let (opening, closing, lines) = match value {
        Value::Object(map) => ("{", "}", render_entries(map, depth + 1, newline)),
        Value::Array(items) => {
            let indent = "\t".repeat(depth + 1);
            let lines = items
                .iter()
                .map(|item| format!("{indent}{}", render_value(item, depth + 1, newline)))
                .collect();
            ("[", "]", lines)
        }
        scalar => return scalar.to_string(),
    };
    let mut parts = vec![opening.to_string()];
    parts.extend(lines);
    parts.push(format!("{}{closing}", "\t".repeat(depth)));
    parts.join(newline)
}

fn render_entries(content: &Map<String, Value>, depth: usize, newline: &str) -> Vec<String> {
    content
        .iter()
        .map(|(key, value)| {
            format!(
                "{}{} = {}",
                "\t".repeat(depth),
                render_key(key),
                render_value(value, depth, newline)
            )
        })
        .collect()
}

fn append_entries(
    text: &[u8],
    target: &Object,
    content: &Map<String, Value>,
    depth: usize,
    newline: &str,
) -> Edit {
    let start = text[..target.body_end]
        .iter()
        .rposition(|&b| !is_space(b))
        .map_or(0, |i| i + 1);
    let mut trailing = text[start..target.body_end].to_vec();
    let closes_on_same_line = target.body_end < text.len() && !trailing.contains(&b'\n');
    if closes_on_same_line {
        trailing = format!("{newline}{}", "\t".repeat(depth.saturating_sub(1))).into_bytes();
    }
    let mut replacement: Vec<u8> = render_entries(content, depth, newline)
        .iter()
        .flat_map(|line| format!("{newline}{line}").into_bytes())
        .collect();
    replacement.extend(trailing);
    Edit {
        start,
        end: target.body_end,
        replacement,
    }
}

fn merge(
    text: &[u8],
    target: &Object,
    content: &Map<String, Value>,
    depth: usize,
    newline: &str,
) -> Vec<Edit> {
    let mut edits = Vec::new();
    let mut missing = Map::new();
    for (key, value) in content {
        match (target.get(key), value) {
            (None, _) => {
                missing.insert(key.clone(), value.clone());
            }
            (
                Some(Item {
                    object: Some(existing),
                    ..
                }),
                Value::Object(incoming),
            ) => {
                edits.extend(merge(text, existing, incoming, depth + 1, newline));
            }
            (Some(existing), _) => edits.push(Edit {
                start: existing.start,
                end: existing.end,
                replacement: render_value(value, depth, newline).into_bytes(),
            }),
        }
    }
    if !missing.is_empty() {
        edits.push(append_entries(text, target, &missing, depth, newline));
    }
    edits
}

pub fn apply(content: &Value, existing: &[u8]) -> Result<Vec<u8>, String> {
    let content = content.as_object().ok_or("content must be a table")?;
    let bom = existing.starts_with(BOM);
    let text = if bom {
        &existing[BOM.len()..]
    } else {
        existing
    };
    if text.iter().all(|&b| is_space(b)) {
        let out = render_entries(content, 0, "\n")
            .iter()
            .flat_map(|line| format!("{line}\n").into_bytes())
            .collect();
        return Ok(super::with_bom(bom, out));
    }
    let newline = if find(text, 0, b"\r\n").is_some() {
        "\r\n"
    } else {
        "\n"
    };
    let (root, depth) = Parser {
        text,
        position: 0,
        nesting: 0,
    }
    .parse_root()?;
    let mut edits = merge(text, &root, content, depth, newline);
    edits.sort_by_key(|edit| edit.start);
    let mut out = Vec::with_capacity(text.len());
    let mut position = 0;
    for edit in edits {
        out.extend_from_slice(&text[position..edit.start]);
        out.extend(edit.replacement);
        position = edit.end;
    }
    out.extend_from_slice(&text[position..]);
    Ok(super::with_bom(bom, out))
}

#[cfg(test)]
mod tests {
    use serde_json::{Value, json};

    const GAME_WRITTEN: &str = "vsync = true
framerate_limit = 75
screen_resolution = [
\t3840
\t2560
]
render_settings = {
\tupscaling_quality = 2
\trenderer = {
\t}
\tview_distance = \"ultra\"
}
data_privacy = 0
";

    fn run(content: Value, existing: &[u8]) -> Vec<u8> {
        super::apply(&content, existing).unwrap()
    }

    fn text(content: Value, existing: &str) -> String {
        String::from_utf8(run(content, existing.as_bytes())).unwrap()
    }

    #[test]
    fn named_keys_change_in_place_and_other_lines_stay() {
        let out = text(
            json!({"vsync": false, "render_settings": {"upscaling_quality": 1, "view_distance": "low"}}),
            GAME_WRITTEN,
        );
        let expected = GAME_WRITTEN
            .replace("vsync = true", "vsync = false")
            .replace("upscaling_quality = 2", "upscaling_quality = 1")
            .replace("\"ultra\"", "\"low\"");
        assert_eq!(out, expected);
    }

    #[test]
    fn setting_the_current_values_changes_nothing() {
        let out = text(
            json!({
                "framerate_limit": 75,
                "screen_resolution": [3840, 2560],
                "render_settings": {"renderer": {}, "view_distance": "ultra"},
            }),
            GAME_WRITTEN,
        );
        assert_eq!(out, GAME_WRITTEN);
    }

    #[test]
    fn missing_keys_are_appended_inside_their_parent() {
        let out = text(
            json!({"a": {"b": {"d": 2}, "e": 3}, "y": 4}),
            "a = {\n\tb = {\n\t\tc = 1\n\t}\n}\nz = 1\n",
        );
        assert_eq!(
            out,
            "a = {\n\tb = {\n\t\tc = 1\n\t\td = 2\n\t}\n\te = 3\n}\nz = 1\ny = 4\n"
        );
    }

    #[test]
    fn missing_parents_are_created() {
        assert_eq!(
            text(json!({"a": {"b": {"c": 1}}}), "z = 1\n"),
            "z = 1\na = {\n\tb = {\n\t\tc = 1\n\t}\n}\n"
        );
    }

    #[test]
    fn an_empty_file_receives_every_kind_of_value() {
        let out = text(
            json!({
                "flag": true,
                "count": 3,
                "scale": 0.5,
                "name": "say \"hi\" \\ é",
                "size": [1, 2],
                "nested": {"spaced key": false},
            }),
            "",
        );
        assert_eq!(
            out,
            "flag = true\ncount = 3\nscale = 0.5\nname = \"say \\\"hi\\\" \\\\ é\"\nsize = [\n\t1\n\t2\n]\nnested = {\n\t\"spaced key\" = false\n}\n"
        );
    }

    #[test]
    fn comments_are_kept_and_never_edited() {
        let cases = [
            (
                "// a = 0\na = 1 // note\n",
                json!({"a": 2}),
                "// a = 0\na = 2 // note\n",
            ),
            (
                "/* a = 0\n*/ a = 1\n",
                json!({"a": 2}),
                "/* a = 0\n*/ a = 2\n",
            ),
            ("a = 1 // last\n", json!({"b": 2}), "a = 1 // last\nb = 2\n"),
            (
                "a = 1 /* two\nlines */\n",
                json!({"b": 2}),
                "a = 1 /* two\nlines */\nb = 2\n",
            ),
            (
                "// only a comment\n",
                json!({"a": 1}),
                "// only a comment\na = 1\n",
            ),
            (
                "s = {\n\t// empty\n}\n",
                json!({"s": {"a": 1}}),
                "s = {\n\t// empty\n\ta = 1\n}\n",
            ),
        ];
        for (existing, content, expected) in cases {
            assert_eq!(text(content, existing), expected, "{existing:?}");
        }
    }

    #[test]
    fn every_sjson_spelling_can_be_set() {
        let cases = [
            (
                "{ \"a\": 1, \"b\": 2 }",
                json!({"a": 3}),
                "{ \"a\": 3, \"b\": 2 }",
            ),
            (
                "{\n\t\"a\": 1\n}\n",
                json!({"b": 2}),
                "{\n\t\"a\": 1\n\tb = 2\n}\n",
            ),
            (
                "s = { a = 1 }\n",
                json!({"s": {"b": 2}}),
                "s = { a = 1\n\tb = 2\n}\n",
            ),
            ("s = {}\n", json!({"s": {"a": 1}}), "s = {\n\ta = 1\n}\n"),
            (
                "a = \"} b = 1\"\nb = 2\n",
                json!({"b": 3}),
                "a = \"} b = 1\"\nb = 3\n",
            ),
            (
                "a = \"\"\"\nb = 1 \"x\"\n\"\"\"\nb = 2\n",
                json!({"b": 3}),
                "a = \"\"\"\nb = 1 \"x\"\n\"\"\"\nb = 3\n",
            ),
            (
                "a = [{ b = 1 } [2 3]]\nb = 2\n",
                json!({"b": 3}),
                "a = [{ b = 1 } [2 3]]\nb = 3\n",
            ),
            ("\"q\\u00e9\" = 1\n", json!({"qé": 2}), "\"q\\u00e9\" = 2\n"),
        ];
        for (existing, content, expected) in cases {
            assert_eq!(text(content, existing), expected, "{existing:?}");
        }
    }

    #[test]
    fn windows_line_endings_are_kept() {
        assert_eq!(
            text(json!({"a": [1], "b": 2}), "a = 0\r\n"),
            "a = [\r\n\t1\r\n]\r\nb = 2\r\n"
        );
    }

    #[test]
    fn a_missing_final_line_ending_stays_missing() {
        assert_eq!(text(json!({"b": 2}), "a = 1"), "a = 1\nb = 2");
    }

    #[test]
    fn bytes_that_are_not_utf8_are_kept() {
        assert_eq!(
            run(json!({"b": 2}), b"a = \"\xff\"\nb = 1\n"),
            b"a = \"\xff\"\nb = 2\n"
        );
    }

    #[test]
    fn a_utf8_bom_is_kept() {
        assert_eq!(
            run(json!({"b": 2}), b"\xef\xbb\xbfa = 1\n"),
            b"\xef\xbb\xbfa = 1\nb = 2\n"
        );
    }

    #[test]
    fn deep_nesting_is_refused_rather_than_overflowing() {
        let deep = format!("a = {}", "[".repeat(50_000));
        let error = super::apply(&json!({"a": 1}), deep.as_bytes()).unwrap_err();
        assert!(error.contains("levels of nesting"), "{error}");
        let fits = format!("a = {}{}\n", "[".repeat(128), "]".repeat(128));
        assert_eq!(text(json!({"b": 1}), &fits), format!("{fits}b = 1\n"));
    }

    #[test]
    fn the_last_duplicate_is_the_one_set() {
        assert_eq!(text(json!({"a": 3}), "a = 1\na = 2\n"), "a = 1\na = 3\n");
    }

    #[test]
    fn objects_and_plain_values_replace_each_other() {
        assert_eq!(
            text(json!({"a": 1, "b": {"c": 2}}), "a = {\n\tx = 1\n}\nb = 0\n"),
            "a = 1\nb = {\n\tc = 2\n}\n"
        );
    }

    #[test]
    fn setting_twice_changes_nothing_more() {
        let content =
            json!({"new": {"list": [1, {"a": "b"}]}, "render_settings": {"renderer": {"x": 1}}});
        let once = text(content.clone(), GAME_WRITTEN);
        assert_eq!(text(content, &once), once);
    }

    #[test]
    fn malformed_files_are_refused_with_the_line() {
        let cases = [
            ("[Display]\nWidth = 800\n", 1),
            ("a = 1\nb 2\n", 2),
            ("a = {\n\tb = 1\n", 3),
            ("a = [\n\t1\n", 3),
            ("a = 1\n}\n", 2),
            ("a =\n", 2),
            ("a = \"unterminated\n", 1),
            ("a = 1\n/* unterminated\n", 2),
            ("\"\\q\" = 1\n", 1),
            ("\"\\u+0e9\" = 1\n", 1),
        ];
        for (malformed, line) in cases {
            let error = super::apply(&json!({"a": 1}), malformed.as_bytes()).unwrap_err();
            assert!(
                error.starts_with(&format!("line {line} of")),
                "{malformed:?}: {error}"
            );
        }
    }
}
