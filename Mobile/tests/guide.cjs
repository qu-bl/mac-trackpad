// Compare the actual shared guide with the Swift source, independent of localized store text.
'use strict';
const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path');
const read=name=>fs.readFileSync(path.resolve(__dirname,name),'utf8');
const swift=read('../../Apple/Sources/PhoneApp.swift');
const client=read('../shared/index.html')+'\n'+read('../shared/app.js');
const practice=swift.split('private enum PracticeGesture:Int,CaseIterable {')[1];
const ids=practice.split('case ')[1].split('\n\n')[0].trim().split(/,\s*/);
require('../shared/gestures.js');
const lessons=globalThis.PadGestures.lessons;
assert.deepEqual(lessons.map(l=>l.id),ids);
for(const [field,swiftKey] of [['title','title'],['detail','instruction']]){
  const block=practice.split('var '+swiftKey+':String {')[1].split('}')[0];
  const values=Object.fromEntries([...block.matchAll(/case \.(\w+): "([^"]+)"/g)].map(m=>[m[1],m[2]]));
  for(const lesson of lessons)assert.equal(lesson[field],values[lesson.id],lesson.id+' '+field);
}
for(const label of ['欢迎使用','Mac 触摸板','已在 GitHub 公开源码','隐私政策','复制 Mac 端下载链接','已复制，在 Mac 上打开即可下载','轻点继续','请用数据线连接电脑','打开电脑端的极简触控板，连接后会自动记住这台设备。','已连接','拔线后可通过 Wi‑Fi 或蓝牙自动重连。','正在重新连接','请保持两台设备在同一局域网，或插入数据线。','正在使用蓝牙。','正在使用 Wi‑Fi。','点击任意位置继续','学习手势','请重新连接 Mac 后继续。','轻点键盘右上角的黑色按键收起键盘','学习完成']){
  assert(swift.includes('"'+label+'"')&&client.includes(label),label);
}
assert.doesNotMatch(client,/扫码|配对码|先体验手势|使用帮助/);
console.log('Welcome, USB onboarding and all '+lessons.length+' gesture titles, instructions and order match iOS.');
