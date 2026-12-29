"""Build immutable vector boards for the receiver. Art editing only."""
from pathlib import Path
import math
import sys
import re
from fontTools.ttLib import TTFont
from vector_art import board, rect, ellipse, shape, fill, poly, obj, Outline, out

font=TTFont(sys.argv[1], fontNumber=2 if sys.argv[1].lower().endswith(".ttc") else -1)
glyphs=font.getGlyphSet()
cmap=font.getBestCmap()
here=Path(__file__).parent
navy='FF132842'
muted='FF58708A'
cyan='FF036B76'
mint='FF6BE7CC'
white='FFFFFFFF'
def text(name,label,size=14,color=navy):
    scale=size/font['head'].unitsPerEm
    run=[glyphs[cmap[ord(c)]] for c in label]
    board(name,sum(g.width*scale for g in run),size)
    s,x=shape(),0
    for glyph in run:
        glyph.draw(Outline(s,x,.865*size,scale,glyphs))
        x+=glyph.width*scale
    fill(s,color)

def line(x,y,w,h,shade):
    return [22,x,y,w,h,*shade]

def dot(x,y,size,c):
    ellipse(x,y,size,size,c)

def pulse():
    board('Signal',44,44)
    dot(22,22,10,mint)
    s=shape(22,22)
    obj(4,{5:s,20:26,21:26})
    fill(s,'366BE7CC')
    obj(31,{55:'Breathe',56:60,57:144,59:1})
    obj(25,{51:s})
    for key in [16,17]:
        obj(26,{53:key})
        for i in range(25):
            obj(30,{67:6*i,68:1,70:.85-.25*math.cos(i*math.pi/12)})
obj(23,{})
board('Base',540,640)
rect(22,534,496,1,'338591A8')
rect(22,457,496,1,'338591A8')
rect(0,0,540,640,line(-230,-320,160,340,[(0,'FFF6FAFF'),(.45,'FFEAF1F8'),(1,'FFFAFBFF')]))
board('Mark',40,40)
dot(24,17,6,mint)
rect(8,11,24,18,'FF193653',5)
rect(6,9,28,22,mint,7)
rect(0,0,40,40,navy,12)
board('Sheet',496,434)
rect(0,0,496,434,'FFEAF1F8',22)
board('Stage',496,310)
for i in range(14):
    rect(163+i*13,285,7,2,'55E7F7FF',1)
for x,y,w,c in [(15,292,440,'9939739D'),(451,21,300,'AA38B7AE'),(328,366,360,'77739ADD')]:
    rect(0,0,496,310,[17,x-248,y-155,x-248+w/2,y-155,(0,c),(1,'001C465D')],26)
rect(0,0,496,310,line(-250,-160,250,152,[(0,'FF122139'),(.6,'FF20405B'),(1,'FF132C42')]),26)
board('Pad',378,216)
for i in range(4):
    for j in range(4):dot(174+i*10,96+j*8,3.2,'506B839E')
rect(2,2,374,210,line(-100,-102,100,116,[(0,'FFE6F0F7'),(.7,'FFD5E2ED'),(1,'FFC0D4E2')]),20)
rect(0,0,378,214,'FFFEFFFF',22)
rect(0,2,378,214,'FF7991A7',22)
board('Touch',52,52)
dot(26,26,18,white)
dot(26,26,22,'FF009B91')
dot(26,26,36,'883CE0BD')
dot(26,26,52,'4041E4CA')
board('Key',32,30)
rect(0,0,32,28,'FFF8FCFF',5)
rect(0,2,32,28,'FF87A4BD',5)
board('Press',32,30)
rect(0,2,32,28,mint,5)
board('Lit',496,54)
rect(0,0,496,54,'99FFFFFF',14)
board('Warning',496,54)
rect(0,0,496,54,'FFFFEEE0',14)
for name,base,knob in [('On','FF027D72',26),('Off','FFADBDCA',4)]:
    board(name,52,30)
    dot(knob+11,15,22,white)
    rect(0,0,52,30,base,15)
for name,col in [('Btn','FFDBE8F2'),('Hover','FFC2E2E8'),('Primary',navy),('Danger','FFFFE4DA')]:
    board(name,104,36)
    rect(0,0,104,36,col,13)
for name in ['Idle','Live','Gone']:
    board(name,12,12)
    dot(6,6,10,{'Idle':'FFFFBE75','Live':'FF1AB596','Gone':'FFA7B7C6'}[name])
pulse()
for row in [
    ('Title','极简触控板',22),('Sub','LINUX    /    1.0   ·   136',11,muted),
    ('Home','控制面板'),('Devices','设备管理'),('Waiting','等待连接',17,white),('Paused','接收已暂停',17,white),
    ('Usb','USB 已连接',17,white),('Wifi','局域网已连接',17,white),('Ble','蓝牙已连接',17,white),
    ('Board','触控板',13,'FFC3E2ED'),('Keyboard','键盘',13,'FFC3E2ED'),
    ('Control','允许控制',17),('Basic','打开手机端，用数据线连接这台电脑',13,muted),
    ('Offline','已暂停指针、键盘和文字输入',13,muted),('Trust','无线配对',17),
    ('Info','开启后插线配对，默认仅通过 USB 临时连接',13,muted),
    ('Radio','插线保存配对，拔线后可无线重连',13,muted),
    ('Ready','五指按住说话，十指按住呼出键盘',13,muted),
    ('Exit','退出'),('Access','授权控制',14,white),('Pending','等待授权',14,white),
    ('XTestError','当前桌面缺少 XTEST 输入扩展',13,'FFA53920'),
    ('Wayland','请在桌面授权后再控制指针和键盘',13,'FFA53920'),
    ('UsbError','无法访问 USB，请检查设备权限后重新插线',13,'FFA53920'),
    ('Error','无法连接，请解锁手机并重新插线',13,'FFA53920'),
    ('TextError','请在支持辅助功能的普通文本框中听写',13,'FFA53920'),
    ('PairError','无法保存本机设置或配对信息',13,'FFA53920'),
    ('Empty','还没有设备',19),('Empty2','插入数据线，解锁手机并打开极简触控板',13,muted),
    ('Paired','已信任',12,cyan),('Temp','仅 USB',12,muted),('Download','前往下载',14,cyan),
    ('Mirror','开启镜像',14,cyan),('EndMirror','停止镜像',14,'FFA53920'),
    ('MirrorTools','缺少镜像组件，请安装 adb 和 scrcpy',13,'FFA53920'),
    ('MirrorAuth','请解锁手机并允许调试，无线连接需要先配对无线调试',13,'FFA53920'),
    ('MirrorReady','请在手机前台打开极简触控板，连接后再试',13,'FFA53920'),
    ('MirrorError','无法启动镜像，请检查连接和 scrcpy 版本',13,'FFA53920'),
    ('Remove','移除',14,'FFA53920'),('Confirm','确认移除',14,'FFA53920'),
    ('Replug','请拔线后重新连接',13,muted),('Next','下一页'),('Prev','上一页'),
    ('DTitle','已连接和已信任的设备',18),('DNote','移除后会断开连接并删除本机配对凭据',13,muted),
    ('Android','Android',16),('Harmony','鸿蒙',16),('Apple','iPhone / iPad',16),
    ('Ask','允许无线配对？',22),('Ask1','打开后，USB 连接会在手机和电脑上保存配对信息。',14,muted),
    ('Ask2','当前手机端会将本机显示为 Mac。鸿蒙可能替换',14,muted),
    ('Ask3','已有的 Mac 配对，可用数据线重新配对原电脑。',14,muted),
    ('Ask4','拔线后支持蓝牙，安卓和鸿蒙还可通过局域网连接。',14,muted),
    ('Enable','开启配对',14,white),('Cancel','取消'),('Rescan','重新扫描'),
    ('NoWifi','局域网发现不可用，请检查 Avahi 服务',13,'FFA53920'),
    ('NoBle','蓝牙广播不可用，请检查蓝牙适配器与 BlueZ',13,'FFA53920'),
    ('Active','使用中',13,cyan),('Settings','接收设置',13,muted),('QuitHint','关闭窗口将最小化，点退出停止接收',12,muted),
]:
    text(*row)
for c in '0123456789abcdef':
    text('digit'+c,c.upper(),12,muted)
labels=re.findall(r'\{\s*(\d+),\s*KEY_\w+,\s*"([^"]+)"', (here.parent/'src/core.hpp').read_text())
assert len(labels)==76,len(labels)
for code,label in labels:
    text('K'+code,label.replace('\\\\','\\'),10 if len(label)>1 else 12)
(here/'TouchPad.riv').write_bytes(out)
print(len(out),'bytes')
