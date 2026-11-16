# CutLoom Sidecar（多品牌 Chrome 执行器 · 待审数据回流 · 只读小组件网关）

本目录为 CutLoom 的可选外挂 Sidecar（Node >= 22.5，零第三方 npm 依赖），完全独立于原生 `CutLoom.app` 编译与运行。

## 安全与人机边界

1. **全 7 端人工把关发布**：B站、小红书、抖音、视频号、YouTube、X、Instagram 全部在自动填好字段并截屏存档 `发布档案/<p>.jpg` 后停留在 `awaiting_user`，由你人工点击最终发布/定时按钮（代码内不包含任何自动点击提交逻辑）。
2. **双品牌 Chrome Profile 物理隔离**：
   - `墨点实验室` → 端口 `9333` (`~/Library/Application Support/CutLoomSidecar/profiles/modian`)
   - `莫扬` → 端口 `9334` (`~/Library/Application Support/CutLoomSidecar/profiles/moyang`)
3. **严格待审数据回流**：粉丝数一律通过 `CutLoom account snapshot add --source agent:maitian-chrome` 进入 `pending`；作品链接与 6h/每日流量一律打包写入 `handoff/inbox/*.json`（`handoff.v2` `ingest_video_data`）。未在 CutLoom 点击「采纳」前，不进入正式 `state.json`。
4. **只读 Widget HTTP 网关**：仅暴露 GET `/api/widget`、`/api/widget/code`、`/api/widget/img`、`/widget`（必须携带 `widgetToken`），只消费 CutLoom `--export widget-summary` 返回的 `status == "active"` 生效数据，绝不曝光待审数据且无写接口。

## 快速使用

```bash
cd /Users/milo/Project/media-workbench/sidecar
cp config.example.json config.json
# 编辑 config.json：确认 pluginDir、cutloomBin、feishuWebhook 与随机 web.widgetToken

# 1. 按品牌分别打开专用 Chrome 扫码登录
node src/hub.mjs login --brand 墨点实验室
node src/hub.mjs login --brand 莫扬
node src/hub.mjs doctor --brand 墨点实验室
node src/hub.mjs doctor --brand 莫扬

# 2. 在 CutLoom 导出 Sidecar 发布包后，执行半自动填表（自动停在 awaiting_user）
node src/hub.mjs run /path/to/exports/publish/<itemId>

# 3. 人工点击发布后：回读链接与定时校对（>60s 偏差发飞书提醒）
node src/hub.mjs sync <episodeId>

# 4. 采集粉丝与作品播放并投递进 CutLoom 待审队列
node src/hub.mjs collect --brand 墨点实验室
node src/hub.mjs collect --brand 莫扬

# 5. 启动只读 iPhone Scriptable 小组件网关（默认 :8787）
node src/widget-server.mjs
```
