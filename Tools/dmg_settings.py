# Layout of the installer window, read by dmgbuild (see make_dmg.sh)
import os
app = defines["app"]; art = defines["art"]
format = "UDZO"
files = [app]
symlinks = {"Applications": "/Applications"}
icon = os.path.join(app, "Contents/Resources/AppIcon.icns")
background = os.path.join(art, "background.png")   # background@2x.png is picked up next to it
window_rect = ((320, 220), (680, 528))             # 500 pt of picture plus the title bar
default_view = "icon-view"
show_toolbar = show_status_bar = show_tab_view = show_pathbar = show_sidebar = False
icon_size = 128
text_size = 13
icon_locations = {"Sticky.app": (170, 200), "Applications": (510, 200)}
