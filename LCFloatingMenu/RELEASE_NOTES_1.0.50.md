### 更新内容

- LiveStore 适配版（replycore fork，基于 dompling 原版 1.0.49）：宿主识别不再要求 `isSideStore`，共享目录走 `LiveStore/Applications` 与 `LiveStore/Tweaks`，经典切换深链走 `livestore-launch`。
- 原生任务窗口改直接调用 LiveStore 现有接口（`MultitaskManager` 运行任务列表/查询、`MultitaskWindowManager` 开窗/激活）；接口不齐的宿主自动回落自适应切换器。
- 自更新源改指向 replycore fork，避免被上游更新覆盖 LiveStore 适配。
