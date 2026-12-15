# FontFetch · 拾字

在 Mac 上选中或拖入多份 Office 文档，查看每种字体出现在哪些文件里、本机能否使用，以及缺失字体的下载结果。检查过程在本机完成，无需 Microsoft Office。

仓库名和命令行工具名均为 `fontfetch`。从 FontCheck 升级时，请将脚本中的 `fontcheck` 改为 `fontfetch`。Mac 应用会沿用「自动下载缺失字体」的设置。

## 打开应用

已构建时，直接双击 `dist/FontFetch.app`。从源码开始时，双击项目根目录的「构建并打开.command」，或在终端运行以下命令。

```sh
Scripts/build.sh
open dist/FontFetch.app
```

运行要求为 macOS 13 或更新版本。构建需要 Swift 5.9 以上的 Xcode 或 Command Line Tools，首次构建需联网拉取已锁定的 ZIPFoundation 0.9.20。脚本生成当前 Mac 架构的本地签名应用和命令行程序，未做 Apple 公证。应用可独立移动，移动命令行程序时请一并保留同级的 `FontFetch_FontCore.bundle` 和第三方许可。

1. 默认开启「自动下载缺失字体」。如需完全离线，在选择文档前关闭开关。
2. 拖入文档或按 ⌘O。选「待补齐」查看有实际用字缺口的字体。离线检查后也可点「下载可用字体」。
3. 点放大镜可定位下载的字体文件。双击文件并在「字体册」中确认安装，然后按 ⌘R 重新检查。下载完成的字体在安装前仍计入待补齐。
4. 「需手动获取」表示目录中找不到对应来源。请向文档提供者或字体厂商获取适用的授权版本。网络或校验失败可在排查后重试。若同名目录已有不同内容，请保留原文件并用命令行指定另一下载目录。

应用和命令行默认将字体和对应的 `OFL.txt` 保存到 `~/Downloads/FontFetch/<字体目录>/`。如果只有旧版目录 `~/Downloads/FontCheck/`，会继续使用它。两个目录都存在时优先使用 `FontFetch`，旧文件会保留在原处。

## 如何判断是否需要下载

拾字按每份文件、字体和样式分别收集实际用到的非空白字符，去重后核对本机和该文件的内嵌字体。空白文本、未使用的样式和字体表中单独列出的名称不会触发下载。

- 本机同名、同样式字体能显示全部用字时，显示「本机可用」。内嵌字体单独覆盖或与本机共同覆盖时，显示「内嵌可用」。子集只需覆盖当前用字，新增文字后应重新检查。
- Word 内嵌资源按字体表中的关系读取，在内存中还原 odttf。核对内部家族名、已知别名和样式。遇到 Word 用临时子集编号替换家族名时，使用字体内部的 PostScript 名。不会把文档自报的替代名当成身份依据。字体不符时仍展示该资源的字符映射命中数，但不把这些命中算作原字体的覆盖。
- 仍有确认的缺口才进入「待补齐」。同一字体只查找、下载一次。文件甲的内嵌字体不能供文件乙使用。自动下载、手动批量下载和命令行共用相同判断，只获取目录中匹配的开放授权字体。
- 只有名称、没有可核验的用字，或内嵌资源损坏且本机无法完整覆盖时，显示「待核实」，不会据此下载。其他文件或样式独立确认的缺口仍会处理。无法确定字体名称的部分会跳过并提示。

## 命令行

```sh
dist/fontfetch 报告.docx 演示.pptx 明细.xlsx
dist/fontfetch --download --output "$HOME/Downloads/项目字体" 报告.docx
dist/fontfetch --json 报告.docx > report.json
```

命令行默认只检查，`--download` 才会联网获取字体。可用 `--` 分隔以短横线开头的文件名。退出码 0 表示处理完成（可以有缺失项），1 表示至少一份文档或一次下载失败，2 表示参数错误。文档出错不会中断其他文件。JSON 含 findings、warnings 和 errors，含本地文件路径，分享前注意检查。

| JSON 状态 | 含义 |
| --- | --- |
| installed | 本机覆盖当前用字 |
| embedded | 依靠文件内嵌字体可覆盖当前用字 |
| unknown | 证据不足，暂不下载 |
| available | 本地目录中找到候选项，尚未下载校验 |
| manual | 没有匹配来源，需手动获取 |
| downloaded / cached | 已下载或已复用通过校验的文件，尚未安装 |
| failed | 请求、校验、写入失败或超过批次限制 |

每条 finding 的 `evidence` 数组按 `document` 和 `style` 展示用字数 `used`、本机命中 `localCovered`、内嵌名称 `embeddedName`、子集标记 `subset`、身份和样式匹配结果 `matches`、内嵌映射命中及缺字数 `embeddedMapped` 和 `embeddedMissing`、合并有效覆盖后的缺口 `missing`，以及结论 `result` 和说明 `reason`。无数据的可选字段省略。用字证据不含原文或逐字清单。

## 识别范围

- Word 支持 docx、docm。检查正文及关联的页眉、页脚、脚注和尾注，解析常见字符及段落样式继承、默认字体和主题。区分西文、东亚和复杂文字，按东亚提示处理破折号等标点。支持单字体 TrueType 和 OpenType 内嵌资源，无需将其安装或另存。
- PowerPoint 支持 pptx、pptm。检查幻灯片文字，读取常见的段落级别、占位符、版式、母版及主题字体。暂不解析 PowerPoint 的内嵌字体文件，检测到对应声明且本机未覆盖时标为待核实。
- Excel 支持 xlsx、xlsm。检查有内容的单元格，读取单元格样式、共享字符串和内联富文本。以存储值或公式缓存为准，不模拟数字及日期显示格式。无缓存的公式不推测字符，不执行公式或宏。
- 按 Unicode 标量直接核对字形映射，忽略空白、控制字符和默认可忽略码位。区分常规、粗体、斜体、粗斜体，不假定软件会合成粗斜体或借用其他家族。不模拟 Office 排版、复杂文字塑形、组合字符序列或可变字体的全部字重。缺少语言信息时，东亚主题优先尝试简体中文。应用私有字体、图表、备注和部分复杂样式可能导致与 Office 实际显示有差异。
- 目录按家族提供下载候选，无法保证具体版本、字重及字形一定满足用字。安装后重新检查可验证是否仍有缺口。
- 加密文档和旧版 doc、ppt、xls 请先另存为未加密的新格式。XML 和字体单个部件限制 32 MiB，每份文档累计读取限制 128 MiB，另有节点数、深度和条目数限制。

## 下载与扩展

固定的 [Google Fonts 仓库版本](https://github.com/google/fonts/tree/97b86ff6f36da243cc5de16185f9e82eebec2970/ofl) 提供 1,989 个带 OFL.txt 的候选目录，优先可变字体或常规款 TTF。候选数量不代表全部经过实测。只向 raw.githubusercontent.com 请求目录中预先指定的文件，服务方会看到所请求的字体路径。文档及其路径不会上传。程序拒绝重定向，核对大小、字体与许可的 Git blob ID 和 Core Text 内部家族名，再保存到新目录。不会静默安装、覆盖已有文件或用相似字体替换。每次最多处理 30 个下载候选，字体预算为 150 MiB，含缓存检查。

共享逻辑在 `Sources/FontCore`。新增格式时实现 `DocumentReader`，在 `Inspector.readers` 注册，两个入口共用格式列表。读取器通过 `References.add(_:text:style:)` 提供用字，只调用 `add(_:)` 的旧读取器仅作提示。实现 `FontInventory.covered` 可替换本机覆盖检查，返回 nil 表示无法核验。实现 `FontSource.lookup` 并注入 `Inspector(sources:)` 可增加下载源，按顺序使用首个候选。每个来源负责其许可、匹配和保存校验。更新目录时在项目根目录执行以下命令，审阅版本及目录差异后重新构建。

```sh
rev=$(head -1 Sources/FontCore/catalog.tsv)
curl -fsSL "https://api.github.com/repos/google/fonts/git/trees/$rev?recursive=1" -o .build/tree.json
python3 Scripts/catalog.py .build/tree.json
```

## 验证

独立 Swift 测试程序可在只装 Command Line Tools 的 Mac 上运行。默认测试在临时目录生成最小 Office 包，使用 macOS 自带的 Arial 构造临时内嵌资源，用模拟来源验证下载调用，无需字体下载。联网模式增加 Lato、Roboto、Ma Shan Zheng 和 Noto Sans SC 的实际下载、离线复用及内部名称校验，完成后清理临时目录。

```sh
swift run FontCoreTests
swift run FontCoreTests --live
```

可选的集成验证会用独立的 Office 写入库生成三份可打开的样例，保留在 `.build/examples/`，并对照发布版命令行的 JSON 结果。

```sh
Scripts/build.sh
python3 -m venv .build/sample-env
.build/sample-env/bin/pip install python-docx==1.2.0 python-pptx==1.0.2 openpyxl==3.1.5
.build/sample-env/bin/python Tests/examples.py
```
