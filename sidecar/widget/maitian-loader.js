// CutLoom 多品牌只读小组件加载器（Scriptable）—— 只需粘贴一次，后续自动更新
const MAITIAN = '__MAITIAN_URL__';
const TOKEN = '__WIDGET_TOKEN__';

const fm = FileManager.local();
const CORE = fm.joinPath(fm.documentsDirectory(), 'cutloom-widget-core.js');
let code = null;

try {
  const req = new Request(`${MAITIAN}/api/widget/code?t=${encodeURIComponent(TOKEN)}`);
  req.timeoutInterval = 6;
  code = await req.loadString();
  if (req.response.statusCode !== 200 || !/Script\.complete\(\)/.test(code)) {
    throw new Error('脚本响应不完整');
  }
  fm.writeString(CORE, code);
} catch {
  code = fm.fileExists(CORE) ? fm.readString(CORE) : null;
}

if (!code) {
  const w = new ListWidget();
  w.url = `${MAITIAN}/widget?t=${encodeURIComponent(TOKEN)}`;
  const t = w.addText('CutLoom · 暂无连接');
  t.font = Font.boldSystemFont(14);
  if (config.runsInWidget) Script.setWidget(w);
  else await w.presentSmall();
  Script.complete();
} else {
  const AsyncFunction = Object.getPrototypeOf(async function () {}).constructor;
  await new AsyncFunction(code)();
}
