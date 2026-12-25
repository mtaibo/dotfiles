"""Tabs as "1  folder  what's running", the active one in a pill.

kitty loads this once per process: changes need a full restart (⌘Q), not a
config reload.
"""

import os

from kitty.fast_data_types import get_boss, wcswidth
from kitty.tab_bar import TabAccessor, as_rgb

SHELLS = {"zsh", "bash", "fish", "sh", "nu"}
REMOTE = {"ssh", "mosh-client"}

DIM = as_rgb(0x8A8A8A)
ALERT = as_rgb(0xD9C278)


def labels(tab):
    """The tab's name and, dimmed after it, the detail (either may be empty)."""
    kitty_tab = get_boss().tab_for_id(tab.tab_id)
    if kitty_tab is not None and kitty_tab.name:
        return kitty_tab.name, ""  # renamed by hand (⇧⌘I)

    info = TabAccessor(tab.tab_id)
    exe = info.active_exe.lstrip("-")
    if exe in REMOTE:
        return tab.title, ""  # the local folder says nothing about a remote shell

    cwd = info.active_wd
    if cwd == os.path.expanduser("~"):
        folder = "~"
    else:
        folder = os.path.basename(cwd) or cwd
    if not folder:
        return tab.title, ""
    if exe in SHELLS:
        return folder, ""
    detail = exe if tab.title.lstrip("-") in SHELLS else tab.title
    return folder, "" if detail == folder else detail


def fit(text, width):
    if wcswidth(text) <= width:
        return text
    while text and wcswidth(text) > width - 1:
        text = text[:-1]
    return text.rstrip() + "…" if width > 0 else ""


def draw_tab(draw_data, screen, tab, before, max_tab_length, index, is_last, extra_data):
    fg = screen.cursor.fg
    pill = screen.cursor.bg if tab.is_active else 0  # 0: the window's own glass

    def draw(text, color, bold=False):
        screen.cursor.fg, screen.cursor.bg = color, pill
        screen.cursor.bold, screen.cursor.italic = bold, False
        screen.draw(text)

    def cap(symbol):
        screen.cursor.fg, screen.cursor.bg = pill, 0
        screen.draw(symbol if tab.is_active else " ")

    number = str(index)
    if max_tab_length < len(number) + 4:  # no room for a name
        draw(number[:max_tab_length], fg, tab.is_active)
        return screen.cursor.x

    room = max_tab_length - 2  # the caps
    cap("")
    draw(number, ALERT if tab.needs_attention else DIM)
    room -= len(number)

    name, detail = labels(tab)
    name = fit(name, room - 2)
    draw("  " + name, fg, tab.is_active)
    room -= 2 + wcswidth(name)
    if detail and room >= 6:  # less would only show an ellipsis
        draw("  " + fit(detail, room - 2), fg if tab.is_active else DIM)
    cap("")

    end = screen.cursor.x
    screen.cursor.fg = screen.cursor.bg = 0
    screen.cursor.bold = False
    if not is_last:
        screen.draw(" ")
    return end
