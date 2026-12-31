import AppKit
import CleanerKit
import DiskCore
import SwiftUI

private enum CollectorSortOrder {
    case addedOrder
    case sizeDesc

    var title: String {
        switch self {
        case .addedOrder: return "加入顺序"
        case .sizeDesc: return "按大小"
        }
    }

    var toggled: CollectorSortOrder {
        self == .addedOrder ? .sizeDesc : .addedOrder
    }
}

struct CollectorDrawerView: View {
    @ObservedObject var viewModel: AppViewModel
    @Environment(\.glassAppearance) private var glass

    @State private var searchText: String = ""
    @State private var selectedSource: CollectorSource? = nil
    @State private var sortOrder: CollectorSortOrder = .addedOrder

    private var presentSources: [CollectorSource] {
        let existing = Set(viewModel.collectorItems.map { $0.source })
        return CollectorSource.allCases.filter { existing.contains($0) }
    }

    private var effectiveSelectedSource: CollectorSource? {
        guard let selected = selectedSource,
              presentSources.contains(selected) else {
            return nil
        }
        return selected
    }

    private var displayedItems: [CollectorItem] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = viewModel.collectorItems.filter { item in
            if let source = effectiveSelectedSource, item.source != source {
                return false
            }
            if !query.isEmpty {
                let matchesName = item.displayName.lowercased().contains(query)
                let matchesSubtitle = item.subtitle.lowercased().contains(query)
                let matchesSource = item.source.displayName.lowercased().contains(query)
                if !matchesName && !matchesSubtitle && !matchesSource {
                    return false
                }
            }
            return true
        }

        switch sortOrder {
        case .addedOrder:
            return filtered
        case .sizeDesc:
            return filtered.sorted { lhs, rhs in
                if lhs.sizeBytes != rhs.sizeBytes {
                    return lhs.sizeBytes > rhs.sizeBytes
                }
                return lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedAscending
            }
        }
    }

    private var isFiltered: Bool {
        effectiveSelectedSource != nil || !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var drawerListHeight: CGFloat {
        let total = viewModel.collectorItems.count
        let estimated = CGFloat(total) * 48 + 12
        return min(236, max(64, estimated))
    }

    var body: some View {
        VStack(spacing: 0) {
            GlassDivider()

            headerBar

            if viewModel.collectorItems.contains(where: { $0.isRunningAppWarning }) {
                runningAppNoticeBar
            }

            GlassDivider()

            listContent
                .frame(height: drawerListHeight)
        }
        .background(GlassSurfaceBackground(role: .footerBar))
        .onChange(of: viewModel.collectorItems.count) { _ in
            if let selected = selectedSource, !presentSources.contains(selected) {
                selectedSource = nil
            }
        }
    }

    private var headerBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "tray.full")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(NativeTheme.accent)

                Text("待清理篮子")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(NativeTheme.primaryText)

                Text(isFiltered
                     ? "\(displayedItems.count) / \(viewModel.collectorItems.count) 项"
                     : "\(viewModel.collectorItems.count) 项")
                    .font(NativeTheme.monospacedDigit(size: 11, weight: .medium))
                    .foregroundColor(NativeTheme.secondaryText)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(NativeTheme.glassSubSurface)
                    )
            }
            .fixedSize()

            if presentSources.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        sourceFilterPill(title: "全部", count: nil, isSelected: effectiveSelectedSource == nil) {
                            selectedSource = nil
                        }
                        ForEach(presentSources) { source in
                            let count = viewModel.collectorItems.filter { $0.source == source }.count
                            sourceFilterPill(
                                title: source.displayName,
                                count: count,
                                isSelected: effectiveSelectedSource == source
                            ) {
                                selectedSource = (effectiveSelectedSource == source) ? nil : source
                            }
                        }
                    }
                    .padding(.vertical, 1)
                }
            }

            Spacer(minLength: 8)

            searchField

            Button(action: { sortOrder = sortOrder.toggled }) {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.system(size: 10.5, weight: .medium))
                    Text(sortOrder.title)
                        .font(.system(size: 11.5, weight: .medium))
                }
                .foregroundColor(NativeTheme.secondaryText)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(NativeTheme.glassSubSurface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(glass.isGlassActive ? NativeTheme.glassBorder : NativeTheme.hairline, lineWidth: 0.8)
                )
            }
            .buttonStyle(PlainButtonStyle())
            .help("切换排序方式（加入顺序 / 按占用大小降序）")

            Button(action: {
                withAnimation(.easeInOut(duration: 0.2)) {
                    viewModel.isCollectorDrawerExpanded = false
                }
            }) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(NativeTheme.secondaryText)
                    .frame(width: 22, height: 22)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(NativeTheme.glassSubSurface)
                    )
            }
            .buttonStyle(PlainButtonStyle())
            .help("收起待清理清单")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private func sourceFilterPill(
        title: String,
        count: Int?,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Text(title)
                if let count = count {
                    Text("\(count)")
                        .font(NativeTheme.monospacedDigit(size: 10.5, weight: .medium))
                        .opacity(0.8)
                }
            }
            .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
            .foregroundColor(isSelected ? .white : NativeTheme.secondaryText)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(
                Capsule()
                    .fill(isSelected ? NativeTheme.accent : NativeTheme.glassSubSurface)
            )
            .overlay(
                Capsule()
                    .stroke(
                        isSelected
                            ? Color.clear
                            : (glass.isGlassActive ? NativeTheme.glassBorder : NativeTheme.hairline),
                        lineWidth: 0.8
                    )
            )
        }
        .buttonStyle(PlainButtonStyle())
    }

    private var searchField: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundColor(NativeTheme.tertiaryText)

            TextField("筛选名称或路径...", text: $searchText)
                .textFieldStyle(PlainTextFieldStyle())
                .font(.system(size: 11.5))
                .foregroundColor(NativeTheme.primaryText)

            if !searchText.isEmpty {
                Button(action: { searchText = "" }) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundColor(NativeTheme.tertiaryText)
                }
                .buttonStyle(PlainButtonStyle())
                .help("清除搜索")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .frame(width: 176)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(NativeTheme.glassSubSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(glass.isGlassActive ? NativeTheme.glassBorder : NativeTheme.hairline, lineWidth: 0.8)
        )
    }

    private var runningAppNoticeBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(NativeTheme.warnAmber)
            Text("篮子中包含正在运行的应用或相关数据，建议先退出对应应用后再执行清理。")
                .font(.system(size: 11))
                .foregroundColor(NativeTheme.primaryText)
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 5)
        .background(NativeTheme.warnAmberBg)
    }

    @ViewBuilder
    private var listContent: some View {
        let items = displayedItems
        if items.isEmpty {
            VStack(spacing: 8) {
                Text("没有匹配当前筛选条件的待清理项")
                    .font(.system(size: 12))
                    .foregroundColor(NativeTheme.secondaryText)
                Button("清除筛选") {
                    searchText = ""
                    selectedSource = nil
                }
                .buttonStyle(SecondaryButtonStyle())
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(items) { item in
                        CollectorBasketRowView(
                            item: item,
                            onInspectAI: { viewModel.inspectWithAI(collectorItem: item) },
                            onQuickLook: { viewModel.quickLookCollectorItem(item) },
                            onRevealInFinder: { viewModel.revealCollectorItemInFinder(item) },
                            onRemove: {
                                withAnimation(.easeInOut(duration: 0.16)) {
                                    viewModel.removeCollectorItem(id: item.id)
                                }
                            }
                        )
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            }
        }
    }
}

private struct CollectorBasketRowView: View {
    let item: CollectorItem
    let onInspectAI: () -> Void
    let onQuickLook: () -> Void
    let onRevealInFinder: () -> Void
    let onRemove: () -> Void

    @State private var isHoveringRow = false
    @State private var isHoveringRemove = false

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                .resizable()
                .frame(width: 20, height: 20)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.displayName)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(NativeTheme.primaryText)
                        .lineLimit(1)

                    Text(item.riskLevel.displayName)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(NativeTheme.riskColor(item.riskLevel))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(NativeTheme.riskBackground(item.riskLevel))
                        )

                    Text(item.source.displayName)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(NativeTheme.secondaryText)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(NativeTheme.glassSubSurface)
                        )

                    if item.deleteContentsOnly {
                        Text("仅清空内容")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(NativeTheme.secondaryText)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(NativeTheme.glassSubSurface)
                            )
                    }

                    if item.isRunningAppWarning {
                        Text("运行中")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(NativeTheme.warnAmber)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(NativeTheme.warnAmberBg)
                            )
                    }
                }

                Text(item.subtitle)
                    .font(.system(size: 11))
                    .foregroundColor(NativeTheme.tertiaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 8)

            HStack(spacing: 10) {
                Button(action: onInspectAI) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 12))
                        .foregroundColor(NativeTheme.accent)
                }
                .buttonStyle(PlainButtonStyle())
                .help("在 AI 面板核对此项作用与风险")

                Button(action: onQuickLook) {
                    Image(systemName: "eye")
                        .font(.system(size: 12))
                        .foregroundColor(NativeTheme.secondaryText)
                }
                .buttonStyle(PlainButtonStyle())
                .help("快速预览")

                Button(action: onRevealInFinder) {
                    Image(systemName: "arrow.up.right.square")
                        .font(.system(size: 12))
                        .foregroundColor(NativeTheme.secondaryText)
                }
                .buttonStyle(PlainButtonStyle())
                .help("在 Finder 中显示")
            }

            Text(ByteFormatting.format(item.sizeBytes))
                .font(NativeTheme.monospacedDigit(size: 12.5, weight: .semibold))
                .foregroundColor(NativeTheme.primaryText)
                .frame(width: 78, alignment: .trailing)

            Button(action: onRemove) {
                Image(systemName: isHoveringRemove ? "xmark.circle.fill" : "xmark.circle")
                    .font(.system(size: 14))
                    .foregroundColor(isHoveringRemove ? NativeTheme.dangerRed : NativeTheme.tertiaryText)
            }
            .buttonStyle(PlainButtonStyle())
            .onHover { hovering in
                isHoveringRemove = hovering
            }
            .help("从待清理篮子移出")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(isHoveringRow ? NativeTheme.glassSubSurface : Color.clear)
        )
        .onHover { hovering in
            isHoveringRow = hovering
        }
    }
}
