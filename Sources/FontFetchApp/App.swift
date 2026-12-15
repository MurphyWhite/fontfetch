import SwiftUI
import UniformTypeIdentifiers
import FontCore

@main
struct FontFetchApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    var body: some Scene {
        Window("FontFetch · 拾字", id: "main") {
            ContentView()
                .frame(minWidth: 660, minHeight: 470)
        }
        .defaultSize(width: 760, height: 540)
        .windowStyle(.hiddenTitleBar)
        .commands { CommandGroup(replacing: .newItem) {} }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@MainActor
final class CheckModel: ObservableObject {
    @Published var files: [URL] = []
    @Published var report: Report?
    @Published var progress = ""
    @Published var missingOnly = false
    var busy: Bool { !progress.isEmpty }

    func start(_ urls: [URL], download: Bool) {
        guard !busy, !urls.isEmpty else { return }
        files = urls
        report = nil
        missingOnly = false
        progress = "正在读取本机字体"
        Task {
            let output = download ? Inspector.defaultFolder : nil
            let result = await Task.detached {
                await Inspector().run(urls, downloadTo: output) { message in
                    Task { @MainActor in self.progress = message }
                }
            }.value
            report = result
            progress = ""
        }
    }
}

struct ContentView: View {
    @StateObject private var model = CheckModel()
    @State private var targeted = false
    @AppStorage("automaticDownloads") private var automatic = true

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = Inspector.readers.flatMap(\.extensions).compactMap { UTType(filenameExtension: $0) }
        panel.prompt = "检查字体"
        if panel.runModal() == .OK { model.start(panel.urls, download: automatic) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text("Aa").font(.system(size: 24, weight: .bold, design: .serif))
                    .foregroundStyle(.white).frame(width: 44, height: 44)
                    .background(.indigo.gradient, in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 3) {
                    Text("FontFetch · 拾字").font(.title2.bold())
                    Text(summary).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                if !model.files.isEmpty {
                    Button("重新检查") { model.start(model.files, download: automatic) }
                        .keyboardShortcut("r")
                    Button("选择新文档…", action: choose).keyboardShortcut("o")
                }
            }
            .controlSize(.large).padding(.horizontal, 28).padding(.top, 28).padding(.bottom, 20)
            .disabled(model.busy)

            Group {
                if model.busy {
                    VStack(spacing: 16) {
                        ProgressView()
                        Text(model.progress).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let report = model.report {
                    results(report)
                } else {
                    welcome
                }
            }
            .padding(.horizontal, 28).padding(.bottom, 22)

            Divider()
            HStack(spacing: 12) {
                Toggle("自动下载缺失字体", isOn: $automatic)
                    .toggleStyle(.switch).controlSize(.small).disabled(model.busy)
                Text("仅获取开放授权字体，安装需另行确认").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button {
                    let folder = Inspector.defaultFolder
                    NSWorkspace.shared.open(FileManager.default.fileExists(atPath: folder.path)
                        ? folder : folder.deletingLastPathComponent())
                } label: {
                    Label("下载目录", systemImage: "folder")
                }.help(Inspector.defaultFolder.path)
            }.padding(.horizontal, 28).padding(.vertical, 16)
        }
        .tint(.indigo)
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay {
            if targeted && !model.busy {
                RoundedRectangle(cornerRadius: 12).stroke(.indigo, lineWidth: 4)
                    .background(.indigo.opacity(0.08)).allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !model.busy, !urls.isEmpty, urls.allSatisfy(\.isFileURL) else { return false }
            model.start(urls, download: automatic)
            return true
        } isTargeted: { targeted = $0 }
    }

    private var summary: String {
        if model.files.count == 1 { return model.files[0].lastPathComponent }
        if !model.files.isEmpty { return "已选择 \(model.files.count) 份文档" }
        return "在本机检查文档，文件不会上传"
    }

    private var welcome: some View {
        VStack(spacing: 0) {
            ZStack {
                page("W", .blue).rotationEffect(.degrees(-13)).offset(x: -52, y: 8)
                page("X", .green).rotationEffect(.degrees(13)).offset(x: 52, y: 8)
                page("P", .orange).offset(y: -4)
            }.padding(.bottom, 32).accessibilityHidden(true)
            Text("拖入文档，检查缺失字体").font(.title2.bold())
            Text("支持 Word、PowerPoint 和 Excel，可一次检查多个文件")
                .foregroundStyle(.secondary).padding(.top, 8)
            Button("选择文档…", action: choose)
                .keyboardShortcut("o").controlSize(.large).buttonStyle(.borderedProminent)
                .padding(.top, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background.opacity(0.6), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.secondary.opacity(0.4),
                                                               style: StrokeStyle(lineWidth: 1.5, dash: [6,5])))
    }

    private func page(_ letter: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(letter).font(.title2.bold()).foregroundStyle(color)
            Capsule().fill(color.opacity(0.4)).frame(width: 32, height: 3)
            Capsule().fill(color.opacity(0.25)).frame(width: 23, height: 3)
        }
        .frame(width: 64, height: 80)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(color.opacity(0.32)))
        .shadow(color: .black.opacity(0.09), radius: 6, y: 4)
    }

    private func results(_ report: Report) -> some View {
        VStack(spacing: 12) {
            HStack {
                Picker("显示", selection: $model.missingOnly) {
                    Text("全部 \(report.findings.count)").tag(false)
                    Text("待补齐 \(report.missing)").tag(true)
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer()
                if report.findings.contains(where: { $0.status == .available || $0.status == .failed }) {
                    Button("下载可用字体") { model.start(model.files, download: true) }.buttonStyle(.borderedProminent)
                } else if report.findings.contains(where: { $0.file != nil }) {
                    Text("双击下载的字体文件，可在「字体册」安装").font(.callout).foregroundStyle(.secondary)
                }
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array((report.errors + report.warnings).enumerated()), id: \.offset) { index, notice in
                        Label(notice, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(index < report.errors.count ? Color.red : Color.orange)
                            .frame(maxWidth: .infinity, alignment: .leading).padding()
                        Divider()
                    }
                    if model.missingOnly && report.missing == 0 && !report.findings.isEmpty {
                        Label("没有已确认需补齐的字体", systemImage: "checkmark.circle").padding(32)
                    }
                    ForEach(report.findings.filter { !model.missingOnly || $0.needsFont }) { item in
                        FontRow(item: item, many: model.files.count > 1)
                        Divider()
                    }
                }.textSelection(.enabled)
            }
            .background(.background, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.quaternary))
        }
    }
}

struct FontRow: View {
    let item: Finding
    let many: Bool
    private var color: Color {
        switch item.status {
        case .installed, .embedded: return .green
        case .failed: return .red
        case .manual, .unknown: return .orange
        default: return .indigo
        }
    }

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "textformat").foregroundStyle(color)
                .frame(width: 36, height: 36).background(color.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 4) {
                Text(item.name).font(.headline)
                ForEach(Array((item.evidence ?? []).enumerated()), id: \.offset) { _, row in
                    let filename = (row.document as NSString).lastPathComponent
                    Text((many ? filename + " · " : "") + row.reason)
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true).help(row.document)
                }
                if item.needsFont {
                    Text(item.detail).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            Text(item.status.title).font(.callout.weight(.medium)).foregroundStyle(color).fixedSize()
            if let file = item.file {
                Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file)]) }
                label: { Image(systemName: "magnifyingglass") }.help("在 Finder 中显示")
            }
        }.padding(.horizontal, 16).padding(.vertical, 12)
    }
}
