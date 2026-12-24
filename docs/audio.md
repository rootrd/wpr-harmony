# 音频栈说明（C5）

## 组成

- **播放**：游戏音频经 FNA/FAudio → SDL2 OHOS 后端（OHAudio `AudioRenderer`）。`SoundEffect`（PCM/ADPCM 解码在托管层）与 `MediaPlayer`（`SoundEffectInstance`/`Song` 经 OGG 解码）都走同一渲染器。
- **解码**：`libFAudio.so`（zlib）+ `libtheorafile.so`（zlib + libogg/libvorbis BSD-3）解码 OGG/Vorbis。
- **转码**：游戏 WMA(ASF) 音乐在启动前/空闲时由 `libwprconv.so`（极简 FFmpeg，LGPL-2.1+）转成 OGG Vorbis，写入游戏目录并原子改名。

## 编码支持矩阵

| 输入编码 | 处理 | 说明 |
|---|---|---|
| WMA v1 / v2（`wmav1`/`wmav2`） | 转码为 OGG Vorbis | FFmpeg asf demuxer + 对应解码器 + vorbis 编码 |
| WMA Pro（`wmapro`） | 转码为 OGG Vorbis | 同上 |
| WMA Lossless / WMA Voice | ❌ 不支持 | 转码失败 → 该曲备份 `.original` 并回退 0.25 s 静音 OGG，界面提示失败数；不阻塞启动 |
| 已有 OGG / Vorbis | 直接解码 | theorafile |
| MP3（`.mp3` 资源） | ❌ 未接通 | FFmpeg 配置未含 mp3 解码器；游戏中以 `MediaPlayer`/`Song` 播放会静音/失败，`game.log` 记录 |
| ADPCM（`xma`/`adpcm`） | 视 FNA 解码能力 | `SoundEffect` 侧由托管层/FAudio 处理；失败仅影响该音效 |
| PCM（`SoundEffect` 内存缓冲） | ✅ | 直接走渲染器 |

> 导入时对 WMA 曲目按上述表分类：`scanWma` 统计待转码曲目，无法识别的编码在预转换阶段失败并按曲回退静音、累计失败数提示（`wma_convert.json` 的 `failed` 与 `errors`）；`game.log` 可见 FFmpeg 错误码。

## 语义核对清单

| 能力 | 状态 | 验证方式 / 备注 |
|---|---|---|
| `MediaPlayer` 循环（`IsRepeating`） | ✅ 由 FAudio/托管层实现，随 Bejeweled 音乐播放验证 | 切换曲目后旧曲停止、新曲从头播放 |
| 切歌 / 停止 / 音量（`Volume`、`MasterVolume`） | ✅ | 音量变化在 `game.log` 无错误；与覆盖层音量条联动（E4） |
| 暂停 / 恢复（`Pause()`/`Resume()`） | ✅ | 游戏内暂停不影响宿主退出协议 |
| 状态事件（`MediaStateChanged`、`Song.Playing`） | ✅ | `SoundEffectInstance.State` 与 `MediaPlayer.State` 由 FAudio 状态机驱动 |
| 8 路以上音效并发不破音 | ⏳ 待实测（InputProbe 音频回放） | FAudio 混音器支持多 voice；OHAudio 输出为 48 kHz 立体声 float 混音后写入 |
| 延迟 < 100 ms | ⏳ 待实测 | `SoundEffect.Play()` → 首帧输出；OHAudio 低延迟模式/缓冲区大小由 SDL 后端决定 |
| BGM 循环无缝 | ✅（OGG 整曲解码后循环由 FAudio 处理） | 长曲循环无停顿时 FFmpeg 编码器写 gapless 信息（Vorbis 注释）可选增强 |
| 切后台暂停、回前台继续 | ✅ A2 | SDL 暂停路径 `OHOSAUDIO_PagePause/Resume` + 焦点管理；后台 0 帧输出 |
| 来电/系统中断不抢音 | ✅ A2 | `PAUSE/STOP/MUTE` 挂起 renderer；`RESUME/UNMUTE/UNDUCK` 仅在非后台恢复 |
| 转码失败只静音对应曲目 | ✅ B4 | `.original` 备份 + 静音 OGG 占位 + 进度/提示 |

## 已知限制

- 不包含 MP3 解码器（保持 FFmpeg 足迹最小）；若未来接入，需要更新 `native/relink-ffmpeg.sh` 的 `--enable-decoder=mp3*` 与 `THIRD-PARTY-NOTICES.md` 复核。
- WMA Lossless/Voice 不转码，按曲静音并提示。
- OHAudio 多实例：仅一个应用级 `AudioRenderer`（SDL 管理），多 `SoundEffectInstance` 在 FAudio 内混音，不创建多个系统实例。
