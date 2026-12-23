import pytest

from steam_config_patcher.files import apply_file_ops
from steam_config_patcher.formats import sjson
from steam_config_patcher.types import PatchOp

GAME_WRITTEN = b"""vsync = true
framerate_limit = 75
screen_resolution = [
\t3840
\t2560
]
render_settings = {
\tupscaling_quality = 2
\trenderer = {
\t}
\tview_distance = "ultra"
}
data_privacy = 0
"""


def test_named_keys_change_in_place_and_other_lines_stay():
    content = {
        "vsync": False,
        "render_settings": {"upscaling_quality": 1, "view_distance": "low"},
    }

    expected = (
        GAME_WRITTEN.replace(b"vsync = true", b"vsync = false")
        .replace(b"upscaling_quality = 2", b"upscaling_quality = 1")
        .replace(b'"ultra"', b'"low"')
    )
    assert sjson.apply(content, GAME_WRITTEN) == expected


def test_patching_with_the_current_values_changes_nothing():
    content = {
        "framerate_limit": 75,
        "screen_resolution": [3840, 2560],
        "render_settings": {"renderer": {}, "view_distance": "ultra"},
    }

    assert sjson.apply(content, GAME_WRITTEN) == GAME_WRITTEN


def test_missing_keys_are_appended_inside_their_parent():
    existing = b"a = {\n\tb = {\n\t\tc = 1\n\t}\n}\nz = 1\n"

    patched = sjson.apply({"a": {"b": {"d": 2}, "e": 3}, "y": 4}, existing)

    assert patched == b"a = {\n\tb = {\n\t\tc = 1\n\t\td = 2\n\t}\n\te = 3\n}\nz = 1\ny = 4\n"


def test_missing_parents_are_created():
    assert sjson.apply({"a": {"b": {"c": 1}}}, b"z = 1\n") == (
        b"z = 1\na = {\n\tb = {\n\t\tc = 1\n\t}\n}\n"
    )


def test_empty_file_receives_every_kind_of_value():
    content = {
        "flag": True,
        "count": 3,
        "scale": 0.5,
        "name": 'say "hi" \\ é',
        "size": [1, 2],
        "nested": {"spaced key": False},
    }

    assert sjson.apply(content, b"").decode() == (
        "flag = true\n"
        "count = 3\n"
        "scale = 0.5\n"
        'name = "say \\"hi\\" \\\\ é"\n'
        "size = [\n\t1\n\t2\n]\n"
        'nested = {\n\t"spaced key" = false\n}\n'
    )


@pytest.mark.parametrize(
    ("existing", "content", "expected"),
    [
        (b"// a = 0\na = 1 // note\n", {"a": 2}, b"// a = 0\na = 2 // note\n"),
        (b"/* a = 0\n*/ a = 1\n", {"a": 2}, b"/* a = 0\n*/ a = 2\n"),
        (b"a = 1 // last\n", {"b": 2}, b"a = 1 // last\nb = 2\n"),
        (b"a = 1 /* two\nlines */\n", {"b": 2}, b"a = 1 /* two\nlines */\nb = 2\n"),
        (b"// only a comment\n", {"a": 1}, b"// only a comment\na = 1\n"),
        (b"s = {\n\t// empty\n}\n", {"s": {"a": 1}}, b"s = {\n\t// empty\n\ta = 1\n}\n"),
    ],
)
def test_comments_are_kept_and_never_edited(existing, content, expected):
    assert sjson.apply(content, existing) == expected


@pytest.mark.parametrize(
    ("existing", "content", "expected"),
    [
        (b'{ "a": 1, "b": 2 }', {"a": 3}, b'{ "a": 3, "b": 2 }'),
        (b'{\n\t"a": 1\n}\n', {"b": 2}, b'{\n\t"a": 1\n\tb = 2\n}\n'),
        (b"s = { a = 1 }\n", {"s": {"b": 2}}, b"s = { a = 1\n\tb = 2\n}\n"),
        (b"s = {}\n", {"s": {"a": 1}}, b"s = {\n\ta = 1\n}\n"),
        (b'a = "} b = 1"\nb = 2\n', {"b": 3}, b'a = "} b = 1"\nb = 3\n'),
        (b'a = """\nb = 1 "x"\n"""\nb = 2\n', {"b": 3}, b'a = """\nb = 1 "x"\n"""\nb = 3\n'),
        (b"a = [{ b = 1 } [2 3]]\nb = 2\n", {"b": 3}, b"a = [{ b = 1 } [2 3]]\nb = 3\n"),
    ],
)
def test_every_sjson_spelling_can_be_patched(existing, content, expected):
    assert sjson.apply(content, existing) == expected


def test_windows_line_endings_are_kept():
    patched = sjson.apply({"a": [1], "b": 2}, b"a = 0\r\n")

    assert patched == b"a = [\r\n\t1\r\n]\r\nb = 2\r\n"


def test_missing_final_line_ending_stays_missing():
    assert sjson.apply({"b": 2}, b"a = 1") == b"a = 1\nb = 2"


def test_bytes_that_are_not_utf8_are_kept():
    assert sjson.apply({"b": 2}, b'a = "\xff"\nb = 1\n') == b'a = "\xff"\nb = 2\n'


def test_the_last_duplicate_is_the_one_patched():
    assert sjson.apply({"a": 3}, b"a = 1\na = 2\n") == b"a = 1\na = 3\n"


def test_objects_and_plain_values_replace_each_other():
    assert sjson.apply({"a": 1, "b": {"c": 2}}, b"a = {\n\tx = 1\n}\nb = 0\n") == (
        b"a = 1\nb = {\n\tc = 2\n}\n"
    )


def test_patching_twice_changes_nothing_more():
    content = {"new": {"list": [1, {"a": "b"}]}, "render_settings": {"renderer": {"x": 1}}}

    once = sjson.apply(content, GAME_WRITTEN)

    assert sjson.apply(content, once) == once


@pytest.mark.parametrize(
    ("malformed", "line"),
    [
        (b"[Display]\nWidth = 800\n", 1),
        (b"a = 1\nb 2\n", 2),
        (b"a = {\n\tb = 1\n", 3),
        (b"a = [\n\t1\n", 3),
        (b"a = 1\n}\n", 2),
        (b"a =\n", 2),
        (b'a = "unterminated\n', 1),
        (b"a = 1\n/* unterminated\n", 2),
    ],
)
def test_malformed_files_are_refused_with_the_line(malformed, line):
    with pytest.raises(ValueError, match=f"^line {line} of"):
        sjson.apply({"a": 1}, malformed)


@pytest.fixture
def install_dir(tmp_path, monkeypatch):
    install = tmp_path / "install"
    install.mkdir()
    monkeypatch.setattr(
        "steam_config_patcher.files.find_app_install_dir", lambda steam_dir, app_id: install
    )
    return install


def test_create_if_missing_writes_just_the_named_keys(tmp_path, install_dir):
    patch_op = PatchOp(
        app_id=553850,
        location="game",
        target="user_settings.config",
        format="sjson",
        content={"vsync": False},
        create_if_missing=True,
    )

    failures = apply_file_ops(tmp_path / "steam", [], [], [patch_op])

    assert failures == []
    assert (install_dir / "user_settings.config").read_text() == "vsync = false\n"
