import CleanerKit
import XCTest

final class DeveloperCleanScannerTests: XCTestCase {
    private func writePayload(_ url: URL, bytes: Int = 8192) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x42, count: bytes).write(to: url)
    }

    private func setAgeDays(_ days: Double, for url: URL) throws {
        let date = Date().addingTimeInterval(-days * 86_400)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    }

    func testAppleXcodeAndPackageAndContainerAIScanning() async throws {
        let fakeHome = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiskLensDevScannerTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fakeHome, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: fakeHome) }

        // 1. Apple / Xcode ecosystem
        try writePayload(fakeHome.appendingPathComponent("Library/Developer/Xcode/DerivedData/AppAlpha-aaa/Build/index.o"))
        try writePayload(fakeHome.appendingPathComponent("Library/Developer/Xcode/DerivedData/AppBeta-bbb/Build/index.o"))
        try writePayload(fakeHome.appendingPathComponent("Library/Developer/Xcode/Archives/2025-11-01/AppAlpha.xcarchive/Info.plist"))
        try writePayload(fakeHome.appendingPathComponent("Library/Developer/Xcode/iOS DeviceSupport/17.5 (21F79)/Symbols/dyld"))
        try writePayload(fakeHome.appendingPathComponent("Library/Developer/CoreSimulator/Devices/UUID-1/data.img"))
        try writePayload(fakeHome.appendingPathComponent("Library/Developer/Xcode/UserData/Previews/Simulator Devices/Sim1/data.bin"))

        // 2. Package managers & IDEs
        try writePayload(fakeHome.appendingPathComponent("Library/Caches/Homebrew/downloads/pkg.tar.gz"))
        try writePayload(fakeHome.appendingPathComponent(".npm/_cacache/content-v2/sha512/blob"))
        try writePayload(fakeHome.appendingPathComponent("Library/pnpm/store/v3/files/pkg.bin"))
        try writePayload(fakeHome.appendingPathComponent("Library/Caches/uv/wheels/numpy.whl"))
        try writePayload(fakeHome.appendingPathComponent(".cargo/registry/cache/index/serde.crate"))
        try writePayload(fakeHome.appendingPathComponent("Library/Caches/JetBrains/IntelliJIdea2025.1/index.dat"))
        try writePayload(fakeHome.appendingPathComponent("Library/Application Support/Code/Cache/Cache_Data/f_0001"))

        // 3. Containers & Local AI Models
        try writePayload(fakeHome.appendingPathComponent("Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw"))
        try writePayload(fakeHome.appendingPathComponent(".ollama/models/blobs/sha256-model"))
        try writePayload(fakeHome.appendingPathComponent(".cache/huggingface/hub/models--Qwen--Qwen2.5-7B-Instruct/snapshots/model.safetensors"))
        try writePayload(fakeHome.appendingPathComponent(".cache/torch/hub/checkpoints/resnet.pt"))

        let scanner = DeveloperCleanScanner(homeDirectoryURL: fakeHome, minItemBytes: 100)
        let result = try await scanner.scanAll(workspaceRoots: [])

        // Verify fine-grained DerivedData splitting
        let ddGroup = try XCTUnwrap(result.groups.first { $0.id == "xcode_derived_data" })
        XCTAssertEqual(ddGroup.items.count, 2)
        XCTAssertTrue(ddGroup.items.allSatisfy { !$0.deleteContentsOnly && $0.canAddToCollector && $0.riskLevel == .safe })

        // Verify Archives & DeviceSupport
        let archiveGroup = try XCTUnwrap(result.groups.first { $0.id == "xcode_archives" })
        XCTAssertEqual(archiveGroup.items.first?.title, "AppAlpha")
        XCTAssertEqual(archiveGroup.items.first?.riskLevel, .review)

        let dsGroup = try XCTUnwrap(result.groups.first { $0.id == "xcode_device_support" })
        XCTAssertEqual(dsGroup.items.first?.title, "iOS 17.5 (21F79)")

        // Verify CoreSimulator Devices is protected from direct collection and offers xcrun CLI
        let simGroup = try XCTUnwrap(result.groups.first { $0.id == "apple_simulators" })
        let simDevices = try XCTUnwrap(simGroup.items.first { $0.id == "apple_coresim_devices" })
        XCTAssertFalse(simDevices.canAddToCollector)
        XCTAssertEqual(simDevices.recommendedCommand?.executableID, .xcrunDeleteUnavailableSimulators)

        // Verify pnpm store is protected from direct collection and recommends prune
        let jsGroup = try XCTUnwrap(result.groups.first { $0.id == "pkg_js" })
        let pnpmStore = try XCTUnwrap(jsGroup.items.first { $0.id == "pkg_pnpm_store_lib" })
        XCTAssertFalse(pnpmStore.canAddToCollector)
        XCTAssertEqual(pnpmStore.recommendedCommand?.executableID, .pnpmStorePrune)

        // Verify Docker & Ollama cannot be directly collected (copy-only CLI)
        let containerGroup = try XCTUnwrap(result.groups.first { $0.id == "containers_runtime" })
        let dockerItem = try XCTUnwrap(containerGroup.items.first { $0.id == "container_docker_vms" })
        XCTAssertFalse(dockerItem.canAddToCollector)
        XCTAssertNil(dockerItem.recommendedCommand?.executableID)
        XCTAssertEqual(dockerItem.recommendedCommand?.displayCommand, "docker system prune -a")

        let ollamaGroup = try XCTUnwrap(result.groups.first { $0.id == "ai_ollama" })
        XCTAssertEqual(ollamaGroup.items.first?.canAddToCollector, false)

        // Verify HuggingFace repo name formatting & individual collectability
        let hfGroup = try XCTUnwrap(result.groups.first { $0.id == "ai_huggingface" })
        let qwenItem = try XCTUnwrap(hfGroup.items.first)
        XCTAssertEqual(qwenItem.title, "Qwen/Qwen2.5-7B-Instruct")
        XCTAssertTrue(qwenItem.canAddToCollector)
        XCTAssertFalse(qwenItem.deleteContentsOnly)
    }

    func testProjectArtifactsSafetyManifestValidationAndDormancy() async throws {
        let fakeHome = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiskLensDevProjects-\(UUID().uuidString)", isDirectory: true)
        let workspace = fakeHome.appendingPathComponent("Workspace", isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: fakeHome) }

        // 1. Valid Node.js project (45 days inactive) with nested node_modules inside node_modules
        let webProj = workspace.appendingPathComponent("old-web-app")
        let pkgJSON = webProj.appendingPathComponent("package.json")
        try writePayload(pkgJSON, bytes: 120)
        try writePayload(webProj.appendingPathComponent("node_modules/react/index.js"))
        try writePayload(webProj.appendingPathComponent("node_modules/pkg-a/node_modules/nested/index.js"))
        try writePayload(webProj.appendingPathComponent(".git/HEAD"), bytes: 64)
        try setAgeDays(45, for: pkgJSON)
        try setAgeDays(45, for: webProj.appendingPathComponent(".git/HEAD"))
        try setAgeDays(45, for: webProj)

        // 2. Valid Rust project with Cargo.toml + target
        let rustProj = workspace.appendingPathComponent("rust-cli")
        try writePayload(rustProj.appendingPathComponent("Cargo.toml"), bytes: 100)
        try writePayload(rustProj.appendingPathComponent("target/debug/app"))

        // 3. Valid SwiftPM project with Package.swift + .build
        let swiftProj = workspace.appendingPathComponent("swift-tool")
        try writePayload(swiftProj.appendingPathComponent("Package.swift"), bytes: 100)
        try writePayload(swiftProj.appendingPathComponent(".build/debug/tool"))

        // 4. FALSE POSITIVE GUARD: folder with `target` and `build` and `Pods` WITHOUT manifests must NOT match
        let plainFolder = workspace.appendingPathComponent("design-assets")
        try writePayload(plainFolder.appendingPathComponent("target/important-doc.bin"))
        try writePayload(plainFolder.appendingPathComponent("build/final-video.bin"))
        try writePayload(plainFolder.appendingPathComponent("Pods/audio-clip.bin"))

        // Pass overlapping roots (workspace + workspace/rust-cli) to verify deduplication
        let scanner = DeveloperCleanScanner(homeDirectoryURL: fakeHome, minItemBytes: 100)
        let result = try await scanner.scanAll(workspaceRoots: [workspace, rustProj])

        XCTAssertEqual(result.scannedWorkspaceRoots.count, 1)

        let artifactTitles = Set(result.projectArtifacts.map { $0.title })
        XCTAssertTrue(artifactTitles.contains("old-web-app / node_modules"))
        XCTAssertTrue(artifactTitles.contains("rust-cli / target"))
        XCTAssertTrue(artifactTitles.contains("swift-tool / .build"))

        // Ensure nested node_modules inside node_modules was pruned and false positives were rejected
        XCTAssertEqual(result.projectArtifacts.count, 3)
        XCTAssertFalse(artifactTitles.contains("design-assets / target"))
        XCTAssertFalse(artifactTitles.contains("design-assets / build"))
        XCTAssertFalse(artifactTitles.contains("design-assets / Pods"))

        // Verify dormancy calculation for 45-day-old project
        let webArtifact = try XCTUnwrap(result.projectArtifacts.first { $0.title == "old-web-app / node_modules" })
        XCTAssertGreaterThanOrEqual(webArtifact.inactiveDays ?? 0, 44)
        XCTAssertEqual(webArtifact.toolchainTag, "Node.js")
        XCTAssertEqual(webArtifact.riskLevel, .safe)
    }

    func testDeveloperKnowledgeBaseAndSafetyGuardUpdates() throws {
        let kb = LocalDirectoryKnowledgeBase()

        let hfContext = FileContextSnapshot(
            sanitizedPath: "~/.cache/huggingface/hub/models--Qwen--Qwen2.5-7B-Instruct",
            name: "models--Qwen--Qwen2.5-7B-Instruct",
            isDirectory: true,
            sizeBytes: 4_000_000_000,
            safetyRisk: .review,
            source: .developerClean
        )
        let hfAnalysis = kb.lookup(context: hfContext)
        XCTAssertNotNil(hfAnalysis)
        XCTAssertEqual(hfAnalysis?.belongsTo, "HuggingFace Hub")

        let previewsContext = FileContextSnapshot(
            sanitizedPath: "~/Library/Developer/Xcode/UserData/Previews/Simulator Devices",
            name: "Simulator Devices",
            isDirectory: true,
            sizeBytes: 2_000_000_000,
            safetyRisk: .safe,
            source: .developerClean
        )
        let previewsAnalysis = kb.lookup(context: previewsContext)
        XCTAssertEqual(previewsAnalysis?.recommendation, .safeToDelete)

        let swiftBuildContext = FileContextSnapshot(
            sanitizedPath: "~/Workspace/demo/.build",
            name: ".build",
            isDirectory: true,
            sizeBytes: 500_000_000,
            safetyRisk: .review,
            source: .developerClean
        )
        XCTAssertEqual(kb.lookup(context: swiftBuildContext)?.recommendation, .safeToDelete)

        let fakeHome = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiskLensSafetyDev-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fakeHome, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: fakeHome) }

        let npmFile = fakeHome.appendingPathComponent(".npm/_cacache/index-v5")
        let simFile = fakeHome.appendingPathComponent("Library/Developer/CoreSimulator/Caches/dyld")
        try writePayload(npmFile, bytes: 256)
        try writePayload(simFile, bytes: 256)

        let guardService = PathSafetyGuard(homeDirectoryURL: fakeHome)
        XCTAssertEqual(guardService.classify(url: npmFile), .safe)
        XCTAssertEqual(guardService.classify(url: simFile), .safe)
    }
}
