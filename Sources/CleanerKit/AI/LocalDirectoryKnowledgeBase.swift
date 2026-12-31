import Foundation

public struct LocalDirectoryKnowledgeBase: Sendable {
    public init() {}

    public func lookup(context: FileContextSnapshot) -> AIFileAnalysis? {
        let path = context.sanitizedPath
        let lowerPath = path.lowercased()
        let lowerName = context.name.lowercased()

        // 1. Always enforce protected system / core paths first
        if context.safetyRisk == .protected {
            return protectedEntry(for: context)
        }

        // 2. Developer & Toolchain directories (high value for disk cleaning)
        if lowerPath.hasPrefix("~/library/developer/xcode/deriveddata") {
            return makeAnalysis(
                summary: "Xcode 编译中间产物与索引缓存目录，删除非常安全。",
                purpose: "保存 Xcode 构建项目时生成的编译缓存、符号索引、中间目标文件与日志。",
                belongsTo: "Apple Xcode",
                recommendation: .safeToDelete,
                deletionImpact: "不会影响任何源代码或项目设置；下次在 Xcode 打开项目时会自动重新索引与增量编译（首次构建会稍慢）。",
                precautions: ["建议先关闭 Xcode 或停止正在进行的构建任务再清理。"],
                suggestedAlternative: "也可只删除已不再开发的旧项目对应子目录。"
            )
        }

        if lowerPath.hasPrefix("~/library/developer/coresimulator") {
            return makeAnalysis(
                summary: "iOS / watchOS / tvOS 模拟器运行环境与设备镜像目录。",
                purpose: "存放 Xcode 模拟器的虚拟设备文件系统、已安装的测试 App 数据和运行时镜像，体积通常非常庞大。",
                belongsTo: "Apple Xcode / CoreSimulator",
                recommendation: .cautionReview,
                deletionImpact: "删除后模拟器内的测试 App 数据和登录态会清空，重新创建模拟器或下载运行时镜像需要重新联网。",
                precautions: ["确认不需要保留模拟器中的本地调试数据。", "建议先退出 Simulator 应用。"],
                suggestedAlternative: "推荐在终端运行 `xcrun simctl delete unavailable` 精准清理不可用的旧版本模拟器。"
            )
        }

        if lowerPath.hasPrefix("~/library/developer/xcode/archives") {
            return makeAnalysis(
                summary: "Xcode 历史打包归档（.xcarchive）与符号表目录。",
                purpose: "保存每次 Product → Archive 生成的应用发布包和 dSYM 崩溃符号文件，常用于排查线上崩溃日志。",
                belongsTo: "Apple Xcode",
                recommendation: .cautionReview,
                deletionImpact: "删除后无法再在 Xcode Organizer 中直接导出该历史版本的 IPA 或本地符号化旧版本崩溃堆栈。",
                precautions: ["若线上版本已不再维护或 dSYM 已上传至崩溃监控平台，可放心删除旧归档。"],
                suggestedAlternative: "保留最近 1~2 个线上发布版本，仅清理早期历史归档。"
            )
        }

        if lowerPath.hasPrefix("~/library/developer/xcode/ios devicesupport")
            || lowerPath.hasPrefix("~/library/developer/xcode/watchos devicesupport") {
            return makeAnalysis(
                summary: "真机调试设备符号缓存目录，可安全清理。",
                purpose: "连接不同 iOS/watchOS 版本的真机进行调试时，Xcode 自动提取的系统调试符号文件。",
                belongsTo: "Apple Xcode",
                recommendation: .safeToDelete,
                deletionImpact: "删除后无副作用；若日后再次连接相同系统版本的真机调试，Xcode 会自动重新提取。",
                precautions: ["可优先清理早已升级淘汰的旧系统版本目录。"]
            )
        }

        if lowerName == "node_modules" && context.isDirectory {
            return makeAnalysis(
                summary: "Node.js 项目的第三方依赖包安装目录，可按需清理并随时重建。",
                purpose: "存放前端或 Node.js 项目通过 npm / yarn / pnpm 安装的依赖库文件，通常包含海量小文件且体积较大。",
                belongsTo: "Node.js / npm / yarn / pnpm",
                recommendation: .safeToDelete,
                deletionImpact: "删除后该项目暂时无法直接运行或构建，但源代码和依赖清单（package.json / lockfile）完好无损。",
                precautions: ["仅建议清理长期未维护或已归档项目的 node_modules。", "恢复时在项目根目录执行 `npm install` / `pnpm install` 即可重建。"]
            )
        }

        if lowerPath.hasPrefix("~/.npm") || lowerPath.hasPrefix("~/library/caches/npm") {
            return makeAnalysis(
                summary: "npm 全局包下载缓存目录，可安全清理。",
                purpose: "缓存通过 npm 下载过的依赖压缩包与元数据，用于加速重复安装。",
                belongsTo: "Node.js / npm",
                recommendation: .safeToDelete,
                deletionImpact: "不影响已安装项目的正常运行；下次安装未缓存的新依赖时需要重新联网下载。",
                precautions: ["避免在正在执行 `npm install` 时删除。"],
                suggestedAlternative: "也可执行 `npm cache clean --force` 进行规范清理。"
            )
        }

        if lowerPath.hasPrefix("~/.pnpm-store") || lowerPath.hasPrefix("~/library/pnpm/store") {
            return makeAnalysis(
                summary: "pnpm 全局内容寻址包存储目录。",
                purpose: "pnpm 将各项目共用的依赖文件集中存放于此，通过硬链接复用到各个项目的 node_modules。",
                belongsTo: "pnpm 包管理器",
                recommendation: .cautionReview,
                deletionImpact: "直接删除后现有项目硬链接虽大多仍可读，但后续安装需重新下载所有依赖。",
                precautions: ["不要随意手动删除整个目录。"],
                suggestedAlternative: "推荐运行 `pnpm store prune` 仅移除不再被任何项目引用的孤立依赖包。"
            )
        }

        if lowerPath.hasPrefix("~/.gradle/caches") || lowerPath.hasPrefix("~/.m2/repository") {
            return makeAnalysis(
                summary: "Java / Android 构建工具的依赖与构建缓存。",
                purpose: "保存 Gradle 或 Maven 从远程仓库下载的 JAR/AAR 依赖包及编译中间产物。",
                belongsTo: lowerPath.contains(".gradle") ? "Gradle / Android Studio" : "Apache Maven",
                recommendation: .safeToDelete,
                deletionImpact: "删除后不会损失项目代码；下次构建项目时需要联网重新下载依赖并重新编译。",
                precautions: ["若处于无外网或内网私有源不稳定环境，请谨慎清理。"]
            )
        }

        if lowerPath.hasPrefix("~/.cargo/registry") || lowerPath.hasPrefix("~/.cargo/git") {
            return makeAnalysis(
                summary: "Rust Cargo 依赖源码与 Crate 缓存目录，可安全清理。",
                purpose: "缓存 crates.io 下载的 Rust 第三方库压缩包与解压源码。",
                belongsTo: "Rust / Cargo",
                recommendation: .safeToDelete,
                deletionImpact: "不影响已编译产物；下次 `cargo build` 时会自动重新拉取所需 crates。",
                precautions: ["正在编译 Rust 项目时请勿清理。"]
            )
        }

        if lowerPath.hasPrefix("~/library/caches/homebrew") {
            return makeAnalysis(
                summary: "Homebrew 安装包下载缓存，可安全清理。",
                purpose: "保存在使用 `brew install` / `brew upgrade` 过程中下载的旧版本软件归档与瓶颈包（bottles）。",
                belongsTo: "Homebrew",
                recommendation: .safeToDelete,
                deletionImpact: "完全不影响已安装软件的正常运行。",
                precautions: ["建议无正在执行的 brew 安装任务。"],
                suggestedAlternative: "也可在终端执行 `brew cleanup -s` 彻底清理缓存。"
            )
        }

        if lowerPath.hasPrefix("~/library/containers/com.docker.docker")
            || lowerPath.hasPrefix("~/.docker") {
            return makeAnalysis(
                summary: "Docker Desktop 虚拟磁盘镜像与容器数据目录。",
                purpose: "存放 Docker 的所有镜像（Images）、容器（Containers）、数据卷（Volumes）与虚拟磁盘文件（Docker.raw）。",
                belongsTo: "Docker Desktop",
                recommendation: .cautionReview,
                deletionImpact: "直接删除整个目录会丢失全部本地容器、镜像及未备份的数据卷（如本地数据库数据）。",
                precautions: ["请勿在 Docker 运行时直接删除 Docker.raw。", "删除前确认容器内无未持久化的重要数据库或配置。"],
                suggestedAlternative: "强烈建议在终端使用 `docker system prune -a` 清理无用镜像和停止的容器。"
            )
        }

        if lowerPath.hasPrefix("~/.ollama") {
            return makeAnalysis(
                summary: "Ollama 本地大语言模型权重文件目录。",
                purpose: "存放通过 Ollama 拉取到本地的 LLM 模型权重（通常单个模型占用 2GB~40GB+）。",
                belongsTo: "Ollama",
                recommendation: .cautionReview,
                deletionImpact: "删除后对应的本地大模型将无法使用，需要重新执行 `ollama pull` 下载。",
                precautions: ["确认不再需要某个本地模型后再清理。"],
                suggestedAlternative: "建议使用 `ollama list` 查看后，通过 `ollama rm <模型名>` 精准删除不用的模型。"
            )
        }

        if (lowerName == ".venv" || lowerName == "venv") && context.isDirectory {
            return makeAnalysis(
                summary: "Python 虚拟环境目录，可按项目需要清理并重建。",
                purpose: "为单个 Python 项目隔离解释器与 pip 安装的第三方依赖库。",
                belongsTo: "Python / pip / uv",
                recommendation: .cautionReview,
                deletionImpact: "删除后该项目需要重新创建虚拟环境并按 requirements.txt / pyproject.toml 安装依赖。",
                precautions: ["确认项目目录中包含完整的依赖清单文件后再删除。"]
            )
        }

        if lowerPath.hasPrefix("~/library/developer/xcode/userdata/previews") {
            return makeAnalysis(
                summary: "Xcode SwiftUI Previews 实时预览模拟器缓存目录，可安全清理。",
                purpose: "保存 Xcode Canvas 渲染 SwiftUI 实时预览时创建的独立模拟器设备快照与临时编译产物，体积经常增长到数十 GB。",
                belongsTo: "Apple Xcode / SwiftUI Previews",
                recommendation: .safeToDelete,
                deletionImpact: "不影响项目源码与常规模拟器；下次打开 SwiftUI Canvas 预览时会自动按需重建。",
                precautions: ["建议先关闭 Xcode 或暂停 Canvas 预览。"]
            )
        }

        if lowerPath.hasPrefix("~/library/caches/org.swift.swiftpm") || lowerPath.hasPrefix("~/library/org.swift.swiftpm") {
            return makeAnalysis(
                summary: "Swift Package Manager 全局依赖缓存目录，可安全清理。",
                purpose: "缓存 SwiftPM 拉取的 Git 仓库镜像、依赖包归档与解析元数据。",
                belongsTo: "Swift Package Manager",
                recommendation: .safeToDelete,
                deletionImpact: "不会影响现有项目源码；下次重新解析 Swift 包依赖时会自动联网拉取。",
                precautions: ["避免在 Xcode 正在 Resolve Package Dependencies 时清理。"]
            )
        }

        if lowerPath.hasPrefix("~/library/caches/cocoapods") {
            return makeAnalysis(
                summary: "CocoaPods 全局依赖包下载缓存，可安全清理。",
                purpose: "缓存通过 pod install 下载的 iOS/macOS 第三方库归档文件。",
                belongsTo: "CocoaPods",
                recommendation: .safeToDelete,
                deletionImpact: "不影响已安装 Pods 的项目；下次安装未缓存的 Pod 时会自动重新下载。",
                precautions: ["也可在终端使用 `pod cache clean --all` 清理。"]
            )
        }

        if lowerPath.hasPrefix("~/library/caches/uv") || lowerPath.hasPrefix("~/.cache/uv") {
            return makeAnalysis(
                summary: "Python uv 包管理器全局缓存目录，可安全清理。",
                purpose: "存放 uv 下载与解压的 Python wheel 包缓存，供多个项目通过硬链接快速复用。",
                belongsTo: "Python / uv",
                recommendation: .safeToDelete,
                deletionImpact: "不影响已创建的虚拟环境；下次安装依赖时需要重新下载所需 wheel 包。",
                precautions: ["也可运行 `uv cache clean` 或 `uv cache prune` 进行规范清理。"]
            )
        }

        if lowerPath.hasPrefix("~/.bun/install/cache") {
            return makeAnalysis(
                summary: "Bun 包管理器下载缓存目录，可安全清理。",
                purpose: "缓存通过 `bun install` 下载的 npm 生态依赖包。",
                belongsTo: "Bun",
                recommendation: .safeToDelete,
                deletionImpact: "不影响现有项目运行；下次安装新依赖时会自动重新拉取。",
                precautions: ["也可执行 `bun pm cache rm` 清理。"]
            )
        }

        if lowerPath.hasPrefix("~/.orbstack") || lowerPath.hasPrefix("~/.colima") {
            let tool = lowerPath.hasPrefix("~/.orbstack") ? "OrbStack" : "Colima"
            return makeAnalysis(
                summary: "\(tool) 容器与轻量 Linux 虚拟机数据目录，请勿直接删除。",
                purpose: "保存 \(tool) 的全部容器镜像、虚拟磁盘、Linux 机器文件系统与持久化数据卷。",
                belongsTo: tool,
                recommendation: .cautionReview,
                deletionImpact: "直接删除会导致所有本地容器、镜像与虚拟机数据全部丢失，且运行中删除可能损坏镜像。",
                precautions: ["请勿直接移至废纸篓。", "清理前确认容器内无未备份的数据库或配置。"],
                suggestedAlternative: "建议在终端运行 `docker system prune -a` 或 `docker builder prune` 安全回收无用层。"
            )
        }

        if lowerPath.hasPrefix("~/.cache/huggingface") {
            return makeAnalysis(
                summary: "HuggingFace Hub 本地模型与数据集缓存目录。",
                purpose: "保存通过 transformers / diffusers / huggingface_hub 拉取的模型权重快照与分词器文件。",
                belongsTo: "HuggingFace Hub",
                recommendation: .cautionReview,
                deletionImpact: "删除单个模型目录仅影响该模型，后续再次使用时会自动从 HuggingFace 重新下载（体积较大需耗时）。",
                precautions: ["可优先删除已不再使用的旧版本或实验性大模型目录。"]
            )
        }

        if lowerPath.hasPrefix("~/.cache/lm-studio") || lowerPath.hasPrefix("~/.lmstudio") {
            return makeAnalysis(
                summary: "LM Studio 本地大模型 GGUF/MLX 权重目录。",
                purpose: "存放通过 LM Studio 下载的本地推理模型文件，单个模型常占用数 GB 至数十 GB。",
                belongsTo: "LM Studio",
                recommendation: .cautionReview,
                deletionImpact: "删除后对应模型将从 LM Studio 中移除，需要时可重新下载。",
                precautions: ["建议关闭正在加载该模型的 LM Studio 进程后再清理。"]
            )
        }

        if lowerPath.hasPrefix("~/library/caches/jetbrains") {
            return makeAnalysis(
                summary: "JetBrains IDE（IntelliJ / WebStorm / PyCharm 等）索引与运行缓存，可安全清理。",
                purpose: "存放代码索引、AST 缓存与历史版本 IDE 遗留缓存，不保存项目代码或 IDE 配置。",
                belongsTo: "JetBrains IDEs",
                recommendation: .safeToDelete,
                deletionImpact: "删除旧版本 IDE 缓存无任何影响；删除当前版本缓存后下次打开项目会自动重新建立索引。",
                precautions: ["清理当前使用的 IDE 缓存前请先退出对应 IDE。"]
            )
        }

        if lowerPath.hasPrefix("~/library/application support/code/cache")
            || lowerPath.hasPrefix("~/library/application support/code/cacheddata")
            || lowerPath.hasPrefix("~/library/application support/code/cachedextensionvsixs")
            || lowerPath.hasPrefix("~/library/application support/cursor/cache")
            || lowerPath.hasPrefix("~/library/application support/cursor/cacheddata")
            || lowerPath.hasPrefix("~/library/application support/cursor/cachedextensionvsixs") {
            let editor = lowerPath.contains("/cursor/") ? "Cursor" : "VS Code"
            return makeAnalysis(
                summary: "\(editor) 编辑器临时运行与扩展安装包缓存，可安全清理。",
                purpose: "保存 \(editor) 的 Electron 网页缓存、V8 字节码缓存或历史插件 .vsix 安装归档。",
                belongsTo: editor,
                recommendation: .safeToDelete,
                deletionImpact: "不会影响用户设置、快捷键、工作区状态或已安装的扩展插件。",
                precautions: ["建议先退出 \(editor) 再执行清理。"]
            )
        }

        if lowerName == ".build" && context.isDirectory {
            return makeAnalysis(
                summary: "Swift Package Manager 项目构建产物目录，可安全清理。",
                purpose: "存放 `swift build` / `swift test` 生成的中间目标文件、依赖检出与可执行产物。",
                belongsTo: "Swift Package Manager",
                recommendation: .safeToDelete,
                deletionImpact: "不影响源码与 Package.swift；下次执行 `swift build` 会自动重新拉取与编译。",
                precautions: ["长期未开发的 Swift 项目清理此目录可快速释放空间。"]
            )
        }

        if lowerName == "target" && context.isDirectory {
            return makeAnalysis(
                summary: "Rust (Cargo) 或 Java (Maven) 项目构建输出目录。",
                purpose: "存放增量编译中间产物、依赖编译结果与最终构建二进制文件（Rust debug 构建尤为占空间）。",
                belongsTo: "Rust Cargo / Apache Maven",
                recommendation: .safeToDelete,
                deletionImpact: "不会损失任何项目源代码；下次执行 `cargo build` 或 `mvn compile` 时会重新编译生成。",
                precautions: ["请确认父目录包含 `Cargo.toml` 或 `pom.xml` 再删除。"]
            )
        }

        if lowerName == "pods" && context.isDirectory {
            return makeAnalysis(
                summary: "CocoaPods 项目第三方依赖安装目录，可按需清理并重建。",
                purpose: "存放由 `pod install` 安装的第三方开源库源码与编译配置。",
                belongsTo: "CocoaPods",
                recommendation: .safeToDelete,
                deletionImpact: "不影响业务代码与 Podfile/Podfile.lock；恢复时在项目目录运行 `pod install` 即可。",
                precautions: ["仅建议清理已归档或长期未维护项目的 Pods 目录。"]
            )
        }

        if (lowerName == "__pycache__" || lowerName == ".next" || lowerName == ".nuxt") && context.isDirectory {
            return makeAnalysis(
                summary: "开发框架或解释器自动生成的构建/字节码缓存目录，可安全清理。",
                purpose: "保存编译缓存、静态页面预渲染产物或 Python `.pyc` 字节码文件以加速本地启动。",
                belongsTo: lowerName == "__pycache__" ? "Python" : "Next.js / Nuxt",
                recommendation: .safeToDelete,
                deletionImpact: "无副作用，下次运行项目或执行构建时会自动重新生成。",
                precautions: ["无需额外准备，避开正在进行的本地构建即可。"]
            )
        }

        if lowerName == ".git" && context.isDirectory {
            return makeAnalysis(
                summary: "Git 版本控制核心仓库数据，强烈建议保留。",
                purpose: "保存该代码仓库的全部提交历史、分支、标签、暂存区以及本地未推送的提交。",
                belongsTo: "Git 版本控制",
                recommendation: .keepRecommended,
                deletionImpact: "删除后该项目会永久丧失本地所有 Git 历史记录与未推送的分支更改，变成普通文件夹。",
                precautions: ["切勿直接删除 .git 目录。"],
                suggestedAlternative: "如果 .git 体积过大，可在项目内执行 `git gc --aggressive --prune=now` 压缩对象库。"
            )
        }

        // 3. Standard macOS ~/Library directories
        if lowerPath.hasPrefix("~/library/caches/") {
            let sub = componentAfter(prefix: "~/library/caches/", in: path)
            return makeAnalysis(
                summary: "应用程序临时缓存目录，通常可安全清理。",
                purpose: "存放 \(sub ?? "应用") 的网络缓存、图片/视频缩略图或临时运算结果，用于加快启动和加载速度。",
                belongsTo: sub ?? "第三方或系统应用",
                recommendation: .safeToDelete,
                deletionImpact: "不会删除账号、文档或个人设置；应用下次启动时会自动重新生成所需缓存（首次加载可能略慢）。",
                precautions: ["建议先退出对应应用再清理缓存，避免文件被占用。"]
            )
        }

        if lowerPath.hasPrefix("~/library/logs/") || lowerPath.hasPrefix("/library/logs/") {
            let sub = componentAfter(prefix: "~/library/logs/", in: path)
                ?? componentAfter(prefix: "/library/logs/", in: path)
            return makeAnalysis(
                summary: "应用运行日志与崩溃诊断记录，可安全清理。",
                purpose: "记录 \(sub ?? "应用/系统") 的运行状态、调试信息和历史崩溃堆栈，仅用于排查故障。",
                belongsTo: sub ?? "macOS / 应用程序",
                recommendation: .safeToDelete,
                deletionImpact: "不影响软件功能或个人数据，仅清除历史排查日志。",
                precautions: ["如果近期正在向开发者反馈该软件的故障，可暂缓清理。"]
            )
        }

        if lowerPath.hasPrefix("~/library/saved application state/") {
            return makeAnalysis(
                summary: "应用窗口位置与上次打开状态缓存，可安全清理。",
                purpose: "保存应用上次关闭时的窗口大小、位置和标签页恢复快照。",
                belongsTo: "macOS 应用状态恢复机制",
                recommendation: .safeToDelete,
                deletionImpact: "清理后应用下次打开将回到默认窗口状态，不会丢失文档或账号数据。",
                precautions: ["清理前建议关闭对应应用。"]
            )
        }

        if lowerPath.hasPrefix("~/library/httpstorages/") || lowerPath.hasPrefix("~/library/webkit/") {
            return makeAnalysis(
                summary: "应用内置网页组件缓存与 HTTP 存储数据。",
                purpose: "保存应用内嵌 WebView 的网页缓存、离线存储及部分 Cookie 会话数据。",
                belongsTo: componentAfter(prefix: "~/library/httpstorages/", in: path)
                    ?? componentAfter(prefix: "~/library/webkit/", in: path)
                    ?? "macOS WebKit / 应用内嵌网页",
                recommendation: .cautionReview,
                deletionImpact: "网页资源缓存会自动重建，但部分应用内嵌网页的登录态可能需要重新登录。",
                precautions: ["建议先退出对应应用；若为常用软件请做好重新登录准备。"]
            )
        }

        if lowerPath.hasPrefix("~/library/containers/") {
            let sub = componentAfter(prefix: "~/library/containers/", in: path)
            return makeAnalysis(
                summary: "沙盒（Sandbox）应用的专属数据容器目录，需谨慎确认。",
                purpose: "App Store 或沙盒化应用的所有配置、缓存、聊天记录与本地数据库均隔离存放在此容器中。",
                belongsTo: sub ?? "沙盒应用程序",
                recommendation: .cautionReview,
                deletionImpact: "如果该应用仍在安装使用，删除整个容器会重置应用设置并清空本地数据（如聊天记录、离线文稿）；若应用已卸载则属于可清理残留。",
                precautions: [
                    "先确认对应应用是否已卸载。",
                    "如仅需释放空间，优先进入容器内的 `Data/Library/Caches` 只清理缓存子目录。"
                ],
                suggestedAlternative: "进入 `Data/Library/Caches` 仅清理其中的缓存文件，保留应用配置与用户数据。"
            )
        }

        if lowerPath.hasPrefix("~/library/group containers/") {
            let sub = componentAfter(prefix: "~/library/group containers/", in: path)
            return makeAnalysis(
                summary: "多组件/套件应用共享数据容器（Group Container），需谨慎确认。",
                purpose: "供同一开发者的主应用、插件、小组件或扩展共享数据库、登录凭据与同步文件（例如微信、Office、1Password 等）。",
                belongsTo: sub ?? "应用套件 / 扩展共享组",
                recommendation: .cautionReview,
                deletionImpact: "直接删除会导致该套件下所有组件丢失共享数据、本地文档或聊天记录。",
                precautions: ["强烈建议先核实关联软件是否仍在日常使用，并确认重要数据已云端同步或备份。"]
            )
        }

        if lowerPath.hasPrefix("~/library/application support/") {
            let sub = componentAfter(prefix: "~/library/application support/", in: path)
            return makeAnalysis(
                summary: "应用程序核心支持数据目录，请先确认归属后再决定。",
                purpose: "保存 \(sub ?? "应用") 的插件、主题、本地数据库、离线资源、账号配置或缓存。",
                belongsTo: sub ?? "第三方应用程序",
                recommendation: .cautionReview,
                deletionImpact: "若软件仍在安装使用，删除整个目录可能清空设置、许可证或本地项目数据；若软件早已卸载，则可安全移至废纸篓。",
                precautions: [
                    "确认该软件是否仍在使用。",
                    "建议先展开查看是否有明显的 `Cache` / `GPUCache` / `Code Cache` 子目录单独清理。"
                ]
            )
        }

        if lowerPath.hasPrefix("~/library/mail") || lowerPath.hasPrefix("~/library/messages") {
            let isMail = lowerPath.hasPrefix("~/library/mail")
            return makeAnalysis(
                summary: isMail ? "Apple 邮件本地信箱与附件数据，建议保留。" : "Apple 信息（iMessage/短信）历史记录与附件，建议保留。",
                purpose: isMail ? "保存「邮件」App 本地同步的所有邮件正文与下载的附件。" : "保存「信息」App 中的聊天数据库以及收发的图片、视频和文件附件。",
                belongsTo: isMail ? "Apple 邮件 (Mail)" : "Apple 信息 (Messages)",
                recommendation: .keepRecommended,
                deletionImpact: "手动删除数据库目录可能导致历史邮件/消息丢失或应用数据库损坏。",
                precautions: ["请勿直接删除整个目录。"],
                suggestedAlternative: isMail ? "建议在「邮件」App 内清理大附件或旧邮箱。" : "可在「系统设置 → 通用 → 储存空间 → 信息」中按体积清理大附件。"
            )
        }

        if lowerPath.hasPrefix("~/library/mobile documents") {
            return makeAnalysis(
                summary: "iCloud 云盘本地同步镜像目录，强烈建议保留。",
                purpose: "存放与 iCloud 云盘同步的个人文稿、桌面文件以及各 App 的云端同步文档。",
                belongsTo: "Apple iCloud Drive",
                recommendation: .keepRecommended,
                deletionImpact: "直接删除其中的文件可能会同步触发 iCloud 云端删除，导致其他 Apple 设备上的文档一并丢失！",
                precautions: ["切勿将此目录当作本地缓存直接清理。"],
                suggestedAlternative: "如需释放本机空间，可在 Finder 右键文件选择「移除下载项」，保留云端副本。"
            )
        }

        // 4. Common file types (installers, archives)
        if !context.isDirectory {
            let ext = (context.name as NSString).pathExtension.lowercased()
            if ["dmg", "pkg"].contains(ext) && lowerPath.hasPrefix("~/downloads/") {
                return makeAnalysis(
                    summary: "下载目录中的软件安装包（.\(ext)），安装完成后通常可安全删除。",
                    purpose: "用于安装 macOS 应用程序的磁盘映像或安装器文件。",
                    belongsTo: "用户下载的软件安装包",
                    recommendation: .safeToDelete,
                    deletionImpact: "如果对应软件已经拖入「应用程序」或完成安装，删除此安装包不会影响已安装软件的正常运行。",
                    precautions: ["确认不再需要离线留存该旧版本安装包。", "删除前若磁盘映像仍处于挂载状态，请先在 Finder 推出。"]
                )
            }
        }

        return nil
    }

    private func protectedEntry(for context: FileContextSnapshot) -> AIFileAnalysis {
        let lowerPath = context.sanitizedPath.lowercased()
        let purpose: String
        let belongsTo: String

        if lowerPath.hasPrefix("/system") || lowerPath.hasPrefix("/usr") || lowerPath.hasPrefix("/bin") || lowerPath.hasPrefix("/sbin") {
            purpose = "macOS 操作系统核心文件与系统完整性保护（SIP）区域，维持系统启动和全部基础服务运行。"
            belongsTo = "macOS 系统核心"
        } else if lowerPath.hasPrefix("~/library/keychains") {
            purpose = "保存 macOS 钥匙串中的所有密码、数字证书、Wi-Fi 凭据与安全密钥。"
            belongsTo = "macOS 钥匙串（Keychain）"
        } else if lowerPath.hasPrefix("~/library/application support/mobilesync") {
            purpose = "保存通过 Finder / iTunes 创建的 iPhone、iPad 本地整机备份数据。"
            belongsTo = "Apple iOS/iPadOS 本地备份"
        } else {
            purpose = "macOS 系统或用户根级关键目录（如桌面、文稿、下载、资源库根路径），用于组织系统或个人核心资产。"
            belongsTo = "macOS 核心目录结构"
        }

        return AIFileAnalysis(
            summary: "受系统安全护栏保护的关键目录，禁止直接删除。",
            purpose: purpose,
            belongsTo: belongsTo,
            recommendation: .protectedDoNotDelete,
            deletionImpact: "直接删除可能导致系统崩溃、个人资料不可逆丢失或系统拒绝操作。",
            precautions: [
                "DiskLens 安全护栏已自动锁定该路径，禁止加入待清理篮子。",
                "如需释放空间，请下钻到其内部具体的非受保护子目录再行分析。"
            ],
            suggestedAlternative: lowerPath.hasPrefix("~/library/application support/mobilesync")
                ? "请通过「系统设置 → 通用 → 储存空间 → iOS 文件」或连接设备在 Finder 中管理备份。"
                : "双击进入该文件夹，针对内部具体占盘的子目录进行排查与清理。",
            source: .localKnowledgeBase
        )
    }

    private func makeAnalysis(
        summary: String,
        purpose: String,
        belongsTo: String,
        recommendation: AIAdviceRecommendation,
        deletionImpact: String,
        precautions: [String],
        suggestedAlternative: String? = nil
    ) -> AIFileAnalysis {
        AIFileAnalysis(
            summary: summary,
            purpose: purpose,
            belongsTo: belongsTo,
            recommendation: recommendation,
            deletionImpact: deletionImpact,
            precautions: precautions,
            suggestedAlternative: suggestedAlternative,
            source: .localKnowledgeBase
        )
    }

    private func componentAfter(prefix: String, in path: String) -> String? {
        let lower = path.lowercased()
        guard lower.hasPrefix(prefix) else { return nil }
        let idx = path.index(path.startIndex, offsetBy: prefix.count)
        let remainder = path[idx...]
        guard let first = remainder.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: true).first else {
            return nil
        }
        return String(first)
    }
}
