# Aidoku 页面翻译版（英/韩/日 → 简体中文）

基于 Aidoku 官方源码（GPL-3.0）加的页面翻译功能，思路参考 VeneraX：
本机 Vision OCR 识别气泡文字 → 谷歌翻译免 Key 接口 → 译文白底标签盖回原位置。
分页模式和条漫模式都支持，结果有缓存。

## 用法
阅读器设置 → 打开「页面翻译（英/韩/日→中文）」→ 打开英文/韩文/日文漫画，
每页会自动识别并翻译，稍等几秒译文出现在气泡上。中文页面会自动跳过不翻。

## 编译出 IPA（需要 GitHub 账号）
1. 把本仓库推到你自己的 GitHub 仓库（或先 fork Aidoku/Aidoku 再把改动文件覆盖上去）
2. 推送后 GitHub Actions 会自动跑 .github/workflows/nightly.yml，
   在 macOS 上编译未签名 IPA
3. 到仓库 Actions 页面下载 Aidoku-iOS_nightly-*.ipa 产物
4. 传到手机用巨魔安装（覆盖原 Aidoku，书库和源保留）

## 已知限制
- 未在真机验证，编译报错把 Actions 日志发回来修
- 白底盖字，不是 VeneraX 的智能消字嵌字
- 谷歌翻译免 Key 接口非官方，可能被限流，翻不动时等一会或换网络
- 长条漫整页图太大时识别会慢
