import json
import re
from dataclasses import dataclass
from typing import NoReturn

_TRIVIA = re.compile(r"(?:[\s,]|//[^\n]*|/\*.*?\*/)*", re.DOTALL)
_STRING = re.compile(r'"""(?P<raw>.*?)"""|"(?:\\.|[^"\\])*"', re.DOTALL)
_BARE = re.compile(r'[^\s,=:\[\]{}"/]+')
_SEPARATOR = re.compile(r"[=:]")
_IDENTIFIER = re.compile(r"[A-Za-z_][A-Za-z0-9_]*")


@dataclass
class _Object:
    entries: dict[str, "_Value"]
    body_end: int


@dataclass
class _Value:
    start: int
    end: int
    object: _Object | None = None


@dataclass
class _Edit:
    start: int
    end: int
    replacement: str


class _Parser:
    def __init__(self, text: str) -> None:
        self._text = text
        self._position = 0

    def parse_root(self) -> tuple[_Object, int]:
        if self._next_is("{"):
            root, depth = self._parse_braced_object(), 1
        else:
            root, depth = self._parse_entries(), 0
        self._skip_trivia()
        if self._position != len(self._text):
            self._fail("a key or the end of the file")
        return root, depth

    def _parse_braced_object(self) -> _Object:
        self._position += 1
        parsed = self._parse_entries()
        if not self._next_is("}"):
            self._fail("a key or '}'")
        self._position += 1
        return parsed

    def _parse_entries(self) -> _Object:
        entries: dict[str, _Value] = {}
        while (key := self._parse_key()) is not None:
            if self._take(_SEPARATOR) is None:
                self._fail(f"'=' after {key}")
            entries[key] = self._parse_value()
        return _Object(entries, self._position)

    def _parse_key(self) -> str | None:
        quoted = self._take(_STRING)
        if quoted is None:
            bare = self._take(_BARE)
            return bare.group() if bare else None
        raw = quoted.group("raw")
        return raw if raw is not None else json.loads(quoted.group(), strict=False)

    def _parse_value(self) -> _Value:
        self._skip_trivia()
        start = self._position
        parsed_object = None
        if self._next_is("{"):
            parsed_object = self._parse_braced_object()
        elif self._next_is("["):
            self._skip_array()
        elif self._take(_STRING) is None and self._take(_BARE) is None:
            self._fail("a value")
        return _Value(start, self._position, parsed_object)

    def _skip_array(self) -> None:
        self._position += 1
        while not self._next_is("]"):
            self._parse_value()
        self._position += 1

    def _next_is(self, character: str) -> bool:
        self._skip_trivia()
        return self._text.startswith(character, self._position)

    def _take(self, token: re.Pattern[str]) -> re.Match[str] | None:
        self._skip_trivia()
        match = token.match(self._text, self._position)
        if match is not None:
            self._position = match.end()
        return match

    def _skip_trivia(self) -> None:
        trivia = _TRIVIA.match(self._text, self._position)
        assert trivia is not None
        self._position = trivia.end()

    def _fail(self, expected: str) -> NoReturn:
        line = self._text.count("\n", 0, self._position) + 1
        raise ValueError(f"line {line} of the sjson file: expected {expected}")


def _render_scalar(value: object) -> str:
    return json.dumps(value, ensure_ascii=False)


def _render_value(value: object, depth: int, newline: str) -> str:
    if isinstance(value, dict):
        opening, closing = "{", "}"
        lines = _render_entries(value, depth + 1, newline)
    elif isinstance(value, list):
        opening, closing = "[", "]"
        indent = "\t" * (depth + 1)
        lines = [indent + _render_value(item, depth + 1, newline) for item in value]
    else:
        return _render_scalar(value)
    return newline.join([opening, *lines, "\t" * depth + closing])


def _render_entries(content: dict, depth: int, newline: str) -> list[str]:
    return [
        f"{'\t' * depth}{_render_key(key)} = {_render_value(value, depth, newline)}"
        for key, value in content.items()
    ]


def _render_key(key: str) -> str:
    return key if _IDENTIFIER.fullmatch(key) else _render_scalar(key)


def _append_entries(
    text: str, target: _Object, content: dict, depth: int, newline: str
) -> _Edit:
    start = len(text[: target.body_end].rstrip())
    trailing = text[start : target.body_end]
    closes_on_same_line = target.body_end < len(text) and "\n" not in trailing
    if closes_on_same_line:
        trailing = newline + "\t" * (depth - 1)
    added = "".join(newline + line for line in _render_entries(content, depth, newline))
    return _Edit(start, target.body_end, added + trailing)


def _merge(
    text: str, target: _Object, content: dict, depth: int, newline: str
) -> list[_Edit]:
    edits: list[_Edit] = []
    missing = {}
    for key, value in content.items():
        existing = target.entries.get(key)
        if existing is None:
            missing[key] = value
        elif existing.object is not None and isinstance(value, dict):
            edits += _merge(text, existing.object, value, depth + 1, newline)
        else:
            rendered = _render_value(value, depth, newline)
            edits.append(_Edit(existing.start, existing.end, rendered))
    if missing:
        edits.append(_append_entries(text, target, missing, depth, newline))
    return edits


def _apply_edits(text: str, edits: list[_Edit]) -> str:
    pieces: list[str] = []
    position = 0
    for edit in sorted(edits, key=lambda edit: edit.start):
        pieces += [text[position : edit.start], edit.replacement]
        position = edit.end
    return "".join([*pieces, text[position:]])


def apply(content: dict, existing: bytes) -> bytes:
    text = existing.decode("utf-8", errors="surrogateescape")
    if not text.strip():
        return "".join(line + "\n" for line in _render_entries(content, 0, "\n")).encode()
    newline = "\r\n" if "\r\n" in text else "\n"
    root, depth = _Parser(text).parse_root()
    merged = _apply_edits(text, _merge(text, root, content, depth, newline))
    return merged.encode("utf-8", errors="surrogateescape")
