from pathlib import Path

app = Path(defines["app"])
assets = Path(defines["assets"])

format = "UDZO"
filesystem = "HFS+"
files = [str(app)]
symlinks = {"Applications": "/Applications"}
icon = str(app / "Contents/Resources/AppIcon.icns")
background = str(assets / "installer-background.png")

window_rect = ((180, 140), (720, 450))
icon_locations = {"DiscSpin.app": (175, 239), "Applications": (539, 239)}
icon_size = 112
text_size = 13
show_toolbar = False
show_sidebar = False
show_status_bar = False
show_pathbar = False
show_tab_view = False
default_view = "icon-view"
arrange_by = None
