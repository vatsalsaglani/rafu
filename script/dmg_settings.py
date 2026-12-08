# dmgbuild settings of the release disk image. script/build_dmg.sh passes
# them with -D app=<path to Rafu.app> -D background=<path to background.png>.
#
# dmgbuild runs this file with `defines` in its namespace. The window shows
# the app on the left patch of Installer/background.png and the link to
# /Applications on the right patch. dmgbuild finds background@2x.png next to
# background.png and joins both into one HiDPI .background.tiff.
import os

app = defines["app"]  # noqa: F821  (dmgbuild provides `defines`)
background = defines["background"]  # noqa: F821

format = "UDZO"
filesystem = "HFS+"
files = [app]
symlinks = {"Applications": "/Applications"}
icon = os.path.join(app, "Contents", "Resources", "Rafu.icns")

# ((x, y), (width, height)). The height includes the title bar, so the
# content area is about 400 points: the art's content area. The PNG is 440
# points tall, so a slightly taller window shows plain background.
window_rect = ((200, 160), (640, 432))
default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
include_icon_view_settings = True
include_list_view_settings = False

arrange_by = None
icon_size = 128
text_size = 13
label_pos = "bottom"
show_icon_preview = False
show_item_info = False
# Icon centres. Keep in step with the patch centres in
# script/render_dmg_background.swift.
icon_locations = {
    os.path.basename(app): (176, 186),
    "Applications": (464, 186),
}
