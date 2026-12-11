"""dmgbuild settings for the branded Miri drag-and-drop macOS installer."""

import os

# Provided via `-D key=value` when invoking dmgbuild from scripts/package-dmg.sh.
app_path = defines.get("app_path", ".build/app/Miri.app")  # noqa: F821
app_name = defines.get("app_name", os.path.basename(app_path))  # noqa: F821
background_path = defines.get("background", "assets/dmg/background.png")  # noqa: F821

format = "UDZO"
compression_level = 9
filesystem = "HFS+"

files = [app_path]
symlinks = {"Applications": "/Applications"}

# dmgbuild automatically discovers background@2x.png next to background.png
# and merges both into a multi-resolution TIFF via /usr/bin/tiffutil.
background = background_path

icon_icns = os.path.join(app_path, "Contents", "Resources", "AppIcon.icns")
if os.path.isfile(icon_icns):
    badge_icon = icon_icns

# window_rect is the outer Finder window frame (340pt canvas + titlebar + path bar = 402pt).
window_rect = ((200, 120), (540, 402))
default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False

icon_size = 88
text_size = 13
# Chevron trail in background.png (540x340) is centered vertically at y=160 (20 + 133 + 7).
icon_locations = {
    app_name: (154, 160),
    "Applications": (386, 160),
}
