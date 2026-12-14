import DiskCore
import SwiftUI

struct LargeFilesView: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        VStack(spacing: 0) {
            filterHeader
            Divider()

            if viewModel.snapshot == nil {
                VStack(spacing: 12) {
                    Spacer()
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.system(size: 36, weight: .light))
                        .foregroundColor(NativeTheme.accent)
                    Text("需要先扫描磁盘或文件夹才能列出大文件")
                        .font(.system(size: 14, weight: .semibold))
                    Button("立即扫描主目录 (~)") {
                        viewModel.startScan(url: FileManager.default.homeDirectoryForCurrentUser)
                    }
                    .buttonStyle(PrimaryAccentButtonStyle())
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let files = viewModel.filteredLargeFiles()
                if files.isEmpty {
                    VStack(spacing: 8) {
                        Spacer()
                        Text("没有符合当前筛选条件的大文件")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundColor(NativeTheme.secondaryText)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 1) {
                            ForEach(files, id: \.id) { node in
                                largeFileRow(node)
                                Divider()
                            }
                        }
                        .styleACard(padding: 8)
                        .padding(18)
                    }
                }
            }
        }
        .background(NativeTheme.canvas)
    }

    private var filterHeader: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(LargeFileFilter.allCases) { filter in
                    let active = viewModel.largeFileFilter == filter
                    Button(filter.title) {
                        viewModel.largeFileFilter = filter
                    }
                    .buttonStyle(PlainButtonStyle())
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(active ? .white : NativeTheme.secondaryText)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(active ? NativeTheme.accent : NativeTheme.canvas)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(active ? Color.clear : NativeTheme.hairline, lineWidth: 1)
                    )
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .background(NativeTheme.card)
    }

    private func largeFileRow(_ node: FileNode) -> some View {
        let checked = viewModel.isCollected(nodeID: node.id)
        let url = viewModel.snapshot?.url(for: node.id) ?? viewModel.selectedScanURL

        return HStack(spacing: 10) {
            Button(action: { viewModel.toggleCollector(nodeID: node.id) }) {
                Image(systemName: checked ? "checkmark.square.fill" : "square")
                    .font(.system(size: 15))
                    .foregroundColor(checked ? NativeTheme.accent : NativeTheme.tertiaryText)
            }
            .buttonStyle(PlainButtonStyle())

            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
                .frame(width: 20, height: 20)

            VStack(alignment: .leading, spacing: 2) {
                Text(node.name)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(NativeTheme.primaryText)
                    .lineLimit(1)
                Text(url.path)
                    .font(.system(size: 11))
                    .foregroundColor(NativeTheme.tertiaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer()

            Button(action: { QuickLookController.shared.preview(url: url) }) {
                Image(systemName: "eye")
                    .font(.system(size: 12))
                    .foregroundColor(NativeTheme.secondaryText)
            }
            .buttonStyle(PlainButtonStyle())
            .help("快速预览")

            Button(action: { NSWorkspace.shared.activateFileViewerSelecting([url]) }) {
                Image(systemName: "arrow.up.right.square")
                    .font(.system(size: 12))
                    .foregroundColor(NativeTheme.secondaryText)
            }
            .buttonStyle(PlainButtonStyle())
            .help("在 Finder 中显示")

            Text(ByteFormatting.format(node.size(using: viewModel.sizeMetric)))
                .font(NativeTheme.monospacedDigit(size: 12.5, weight: .semibold))
                .foregroundColor(NativeTheme.primaryText)
                .frame(width: 84, alignment: .trailing)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
    }
}
