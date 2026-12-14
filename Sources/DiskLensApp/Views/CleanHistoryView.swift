import CleanerKit
import DiskCore
import SwiftUI

struct CleanHistoryView: View {
    @ObservedObject var viewModel: AppViewModel

    private static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateStyle = .short
        df.timeStyle = .medium
        return df
    }()

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("清理审计记录")
                        .font(.system(size: 14, weight: .semibold))
                    Text("累计释放 \(ByteFormatting.format(viewModel.totalHistoryBytesFreed)) · 共 \(viewModel.auditEntries.count) 条记录")
                        .font(NativeTheme.monospacedDigit(size: 11.5))
                        .foregroundColor(NativeTheme.secondaryText)
                }
                Spacer()
                Button("刷新") {
                    viewModel.reloadAuditHistory()
                }
                .buttonStyle(SecondaryButtonStyle())
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(GlassSurfaceBackground(role: .headerBar))

            GlassDivider()

            if viewModel.auditEntries.isEmpty {
                VStack(spacing: 10) {
                    Spacer()
                    Image(systemName: "clock")
                        .font(.system(size: 32, weight: .light))
                        .foregroundColor(NativeTheme.tertiaryText)
                    Text("暂无清理记录")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundColor(NativeTheme.secondaryText)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 1) {
                        ForEach(viewModel.auditEntries) { entry in
                            HStack(spacing: 10) {
                                Image(systemName: entry.succeeded ? "checkmark.circle.fill" : "xmark.circle.fill")
                                    .foregroundColor(entry.succeeded ? NativeTheme.safeGreen : NativeTheme.dangerRed)

                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(entry.displayName)
                                            .font(.system(size: 12.5, weight: .medium))
                                            .lineLimit(1)
                                        Text(entry.mode.displayName)
                                            .font(.system(size: 10.5))
                                            .foregroundColor(NativeTheme.secondaryText)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1)
                                            .background(RoundedRectangle(cornerRadius: 4).fill(NativeTheme.glassSubSurface))
                                    }
                                    Text("\(Self.dateFormatter.string(from: entry.timestamp)) · \(entry.path)")
                                        .font(.system(size: 11))
                                        .foregroundColor(NativeTheme.tertiaryText)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    if let err = entry.errorMessage {
                                        Text(err)
                                            .font(.system(size: 11))
                                            .foregroundColor(NativeTheme.dangerRed)
                                    }
                                }

                                Spacer()

                                Text(ByteFormatting.format(entry.bytesFreed))
                                    .font(NativeTheme.monospacedDigit(size: 12.5, weight: .semibold))
                                    .foregroundColor(NativeTheme.primaryText)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            GlassDivider()
                        }
                    }
                    .styleACard(padding: 6)
                    .padding(12)
                }
            }
        }
        .background(Color.clear)
    }
}
