"""Produce Android-only assets in the private build directory, leaving the shared source intact."""
from pathlib import Path
import os, re, shutil, sys
src=Path(__file__).resolve().parent
target=Path(sys.argv[1]).resolve()
if target == src.parents[1]/'shared' or target.name!='assets': raise SystemExit('需要临时 assets 目录')
def replace(s, start, end, value):
    if s.count(start)!=1 or s.count(end)!=1: raise ValueError(start)
    i=s.index(start)
    return s[:i]+value+s[s.index(end,i)+len(end):]
html=target/'index.html'
page=replace(html.read_text(),'<!-- support-start -->','<!-- support-end -->',(src/'support.html').read_text())
page=replace(page,'<!-- details-start -->','<!-- details-end -->',
             '<p>适配新系统、真机测试和上架审核都需要时间。</p>'
             '<p>安卓版永久免费。如果你愿意支持我，欢迎试试我做的另一款应用「千机百变」。</p>'
             '<p>源码已公开，你也可以自行构建免提醒版。</p>')
html.write_text(page)
support=(src/'support.js').read_text()
# Build-time option only. The installed app never exposes a switch to suppress reminders.
if os.environ.get('PAD_SELF_BUILT')=='1':
    if support.count('available:()=>true')!=1: raise ValueError('无法设置自建版本')
    support=support.replace('available:()=>true','available:()=>false')
(target/'support.js').write_text(support)
css=target/'app.css'
text=css.read_text()
text=text[:text.index('#support{')]+(src/'support.css').read_text()+text[text.index('#cover{display:'):]
text=re.sub(r'#(?:price|purchase|subline)\{[^{}]*\}', '', text)
css.write_text(text)
motion=target/'motion.js'
js=replace(motion.read_text(),'  function strip(i){','  function finale(', '  function finale(')
js=replace(js,'  function seal(t){','    canvas.hidden=false;canvas.style.zIndex=paid?1:3;',"""  function play(){
    stop();const end=3.04,canvas=$('paper'),g=canvas.getContext('2d');
    if(reduce())return;
    canvas.hidden=false;canvas.style.zIndex=3;""")
js=js.replace('      if(paid&&(t<2.5||t>=end))seal(t);','').replace('(paid?shower:finale)(', 'finale(')
motion.write_text(js)
for path in [html,css,*target.glob('*.js')]:
    if any(term in path.read_text() for term in ['买断','恢复购买','立即购买','付费','收费','purchase','freshPurchase','storeBusy']):
        raise ValueError('安卓资源仍有购买入口 '+path.name)
