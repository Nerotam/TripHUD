# TripHUD

> 行车数据可视化 HUD · 将 Trip_*.json 行程数据渲染为带透明通道的 HUD 视频，可直接叠加到原始行车视频上。

<p align="center">
  <img src="docs/screenshots/main.png" width="720" alt="TripHUD 主界面" />
</p>

---

## 它做什么

把车机/手机 App 导出的 JSON 行程数据（GPS 速度 + 三轴 IMU 加速度 + 事件），转换为一段 **带透明通道的视频**（HEVC with Alpha），里面包含速度、G 值、加减速等可视化仪表。你拿到这段视频后，可以叠加到原始行车录像之上，做成 ToB 工程测试报告、车评剪辑、智驾路测复盘等内容。

## 主要组件

| 组件 | 形态 | 可调 |
|---|---|---|
| **速度仪表** | 270° 圆形弧 + 中央大字读数 | 颜色 / 大小 / 满速 / 粗细 / 圆角 |
| **G 雷达盘** | 单外环 + 向量指针 + 舒适区填充 | 颜色 / 大小 / 满偏 G / 舒适区阈值 |
| **加速度双向条** | 两条横向 bar，端标 `刹/加` `左/右` + 实时数值 | 颜色 / 大小 / 满偏 G |
| **加速度趋势图** | 横/纵 G 折线，可配历史时长 | 颜色 / 线宽 / 历史秒数 / 尺寸 |
| **G 数字** / **时间标签** | 纯文本叠加 | 字号 / 颜色 / 透明度 / 位置 |

每个组件均可独立显示/隐藏，所有颜色、大小、位置都通过右侧 Inspector 实时调节。

## 数据流

```
Trip_*.json
  ↓  JSON 解析（后台线程，不卡 UI）
  ↓  静止段中位数估算重力向量，从 IMU 扣除
  ↓  Catmull-Rom 插值到 60fps
  ↓  HUD 渲染（CGContext）
  ↓  AVAssetWriter（HEVC with Alpha）
TripHUD.mov
```

## 下载使用

到 [Releases 页](https://github.com/Nerotam/TripHUD/releases) 下载最新 `TripHUD.app.zip`。

**首次打开 macOS 会拦截**（因为没付 Apple Developer 签名），三种解决方法任选：

```bash
# A. 终端命令去掉隔离标记
xattr -dr com.apple.quarantine /Applications/TripHUD.app
```

```
# B. 在 Finder 里右键 .app → 打开 → 弹窗里再点"打开"
# C. 系统设置 → 隐私与安全性 → 点 "仍要打开"
```

进入 App 后：
1. 拖入 `Trip_xxxxx.json` 文件（或菜单选择）
2. 右侧 Inspector 调整组件样式
3. 选择导出参数：分辨率（540p / 720p / 1080p / 4K）× 帧率（25/30/50/60）
4. 点 **导出 HUD** → 选保存位置

导出的 .mov 文件带 alpha 通道，可以直接拖进 FCP / Premiere / DaVinci 叠加到底层视频上。

## 输入数据格式

`Trip_*.json` 的核心字段：

| 字段 | 说明 |
|---|---|
| `trip_id` | 行程 ID |
| `metadata.distance_km` / `duration_min` / `avg_speed_kmh` / `event_count` | 行程汇总 |
| `trajectory[]` | 时间戳 + GPS 速度 + 三轴加速度（约 1 Hz） |
| `events[]` | 颠簸 / 晃动事件，含位置与类型 |

具体 schema 见 [`TripHUD/TripDataModel.swift`](TripHUD/TripDataModel.swift)。

## 开发

环境：**macOS 15+ / Xcode 17+**

```bash
git clone https://github.com/Nerotam/TripHUD.git
cd TripHUD
open TripHUD.xcodeproj
# Cmd + R 运行
```

发版流程（每次给别人发新包都跑一遍）：

```bash
# 构建号 +1（每次都改）
agvtool next-version -all

# 主版本号（功能里程碑时才改）
agvtool new-marketing-version 1.2

# 提交 + 打 tag + 推送
git commit -am "bump version 1.2"
git tag -a v1.2 -m "v1.2 — 新功能描述"
git push && git push --tags

# Archive 出 .app
xcodebuild -project TripHUD.xcodeproj -scheme TripHUD \
  -configuration Release -archivePath build/TripHUD.xcarchive archive

# 打包 zip
ditto -c -k --keepParent \
  build/TripHUD.xcarchive/Products/Applications/TripHUD.app \
  build/TripHUD.app.zip
```

## 致谢

- 数据底层来自 **@Rocky** 的 Puked App
- 在 Claude 等 AI 工具协助下开发

## 版本历史

见 [Releases](https://github.com/Nerotam/TripHUD/releases)。
