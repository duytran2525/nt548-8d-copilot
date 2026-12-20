"""Embed the PR evidence and OFL fonts. Python 3.10+, no third-party modules."""
from pathlib import Path
from base64 import b64encode
from urllib.request import urlopen
from hashlib import sha512
import re, tarfile, io, json
src = Path(__file__).resolve().parent
out = src.parent
ev = out / "evidence"
assets = ev / "tv2-o1-grafana-screenshots"
deck = out / "NT548-8D-Copilot-Slide.html"
def b64(b): return b64encode(b).decode()
def fonts():
    if deck.exists():
        match = re.search(r'<style id="fonts">(.*?)</style>',deck.read_text("utf-8"), re.S)
        if match: return match[1]
    sheets = []
    for name,weights,signature in [
        ("montserrat",(600,700),"VdIu3cnNYsyqT7MNt6IV9vLdSjFnoI+ZoZwSoY6Rs28fWKsd9kZ76JcwE2i9ONC98Tkadvrhjy838WMnGa+NwQ=="),
        ("poppins",(400,500,600),"sH7ktN6Hs8VatX6SgvQCVDXk3HonZZNMPhjJT3PaY/4qhzDWKDcqydQG/550sqbjiSLrEqHTsr0EnAT+zcgq/A==")]:
        data=urlopen(f"https://registry.npmjs.org/@fontsource/{name}/-/{name}-5.3.1.tgz",timeout=45).read()
        assert b64(sha512(data).digest())==signature
        with tarfile.open(fileobj=io.BytesIO(data)) as package:
            def read(file): return package.extractfile("package/"+file).read()
            sheets.append("/* "+read("LICENSE").decode()+" */")
            for weight in weights:
                for lang in ("latin","latin-ext","vietnamese"):
                    path=f"files/{name}-{lang}-{weight}-normal.woff2"
                    if "package/"+path not in package.getnames(): continue
                    sheets.append(f"@font-face{{font-family:{name};font-weight:{weight};src:url(data:font/woff2;base64,{b64(read(path))}) format('woff2')}}")
    return "\n".join(sheets)
def build():
    html=(src/"slides.html").read_text("utf-8")
    perf=ev/"tv2-k1-k2-win11-compose"
    stats=json.loads((perf/"compare-result.json").read_text())
    for key,value in {"FONTS":fonts(),"UI":b64((assets/"eightd-copilot-ui.png").read_bytes()),
        "GRAFANA":b64((assets/"grafana-eightd-dashboard.png").read_bytes()),
        "K6":json.dumps([stats[p]["medianP95Ms"] for p in ("before","after")])}.items():
        token="__"+key+"__"
        assert html.count(token)==1,token
        html=html.replace(token,value)
    deck.write_text(html,encoding="utf-8",newline="\n")
    print(deck)
if __name__=="__main__": build()
