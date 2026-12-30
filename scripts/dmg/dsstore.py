# Finder の表示を書いた DS_Store を作る。引数はボリューム「いたまえ」を付けた場所と出力先
# 要: pip install ds_store mac_alias
import sys
from ds_store import DSStore
from mac_alias import Alias

volume, out = sys.argv[1:]
background = Alias.for_file(volume + "/.background/background.tiff")
# 参照にはボリュームを付けた場所が入る。利用者の Mac で付く場所に直す（作った人のパスを残さない）
background.volume.posix_path = "/Volumes/いたまえ"

with DSStore.open(out, "w+") as d:
    d["."]["vSrn"] = ("long", 1)
    d["."]["bwsp"] = {
        # 高さは中身の 400 とタイトルバーの 28
        "WindowBounds": "{{200, 160}, {660, 428}}",
        "ShowToolbar": False, "ShowSidebar": False, "ShowPathbar": False,
        "ShowStatusBar": False, "ShowTabView": False, "ContainerShowSidebar": False,
        "PreviewPaneVisibility": False, "SidebarWidth": 0,
    }
    d["."]["icvp"] = {
        "viewOptionsVersion": 1, "arrangeBy": "none", "iconSize": 128.0, "textSize": 13.0,
        "labelOnBottom": True, "showIconPreview": True, "showItemInfo": False,
        "gridSpacing": 100.0, "gridOffsetX": 0.0, "gridOffsetY": 0.0, "scrollPositionX": 0.0, "scrollPositionY": 0.0,
        "backgroundType": 2, "backgroundColorRed": 1.0, "backgroundColorGreen": 1.0, "backgroundColorBlue": 1.0,
        "backgroundImageAlias": background.to_bytes(),
    }
    d["."]["icvl"] = ("type", b"icnv")
    d["Itamae.app"]["Iloc"] = (180, 170)
    d["Applications"]["Iloc"] = (480, 170)
