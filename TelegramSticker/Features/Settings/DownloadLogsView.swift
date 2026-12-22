import SwiftUI

struct DownloadLogsView: View {
    @State private var selection = Set<UUID>()
    @State private var selecting = false
    @State private var opened: UUID?
    private var store: DownloadDiagnostics { .shared }
    private var operations: [DownloadLogOperation] { Array(store.operations.reversed()) }
    /// One pass per update. Counting inside each row scanned the whole log once per operation.
    private var counts: [UUID: (lines: Int, issues: Int)] {
        store.entries.reduce(into: [:]) { counts, entry in
            guard let id = entry.operationID else { return }
            counts[id, default: (0, 0)].lines += 1
            if entry.isIssue { counts[id, default: (0, 0)].issues += 1 }
        }
    }
    var body: some View {
        let counts = counts
        List {
            Section {
                if operations.isEmpty { Text("아직 기록된 작업이 없어요.").foregroundStyle(.secondary) }
                ForEach(operations) { operation in
                    // The same button in both modes. As two kinds of row, the old text and the shifted
                    // new text would be drawn over each other while the mode changes.
                    Button {
                        if !selecting { opened = operation.id }
                        else if !selection.insert(operation.id).inserted { selection.remove(operation.id) }
                    } label: {
                        HStack {
                            if selecting {
                                Image(systemName: selection.contains(operation.id) ? "checkmark.circle.fill" : "circle")
                                    .contentTransition(.symbolEffect(.replace))
                                    .appMotion(selection.contains(operation.id))
                                    // Moves in step with the text it pushes aside.
                                    .transition(.move(edge: .leading).combined(with: .opacity))
                            }
                            row(operation, counts[operation.id] ?? (0, 0))
                            // Keeps its space, or the dates would slide over it.
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                                .opacity(selecting ? 0 : 1).accessibilityHidden(true)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            } footer: {
                Text("최근 작업 40개를 보관해요. 작업을 열면 팩별 기록과 오류를 확인할 수 있어요. 각 작업의 상세 기록은 최근 3,000줄까지 유지해요.")
            }
        }
        .appMotion(operations.map(\.id))
        .navigationDestination(item: $opened) { DownloadOperationLogsView(id: $0) }
        .navigationTitle("다운로드 기록")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                SelectionToggleButton(active: selecting, title: "선택") { SelectionToggleButton.update { selecting.toggle(); selection.removeAll() } }
                    .disabled(operations.isEmpty)
            }
            if selecting {
                ToolbarSpacer(.flexible, placement: .bottomBar)
                ToolbarItem(placement: .bottomBar) {
                    Button(selection.isEmpty ? "복사" : "\(selection.count)개 복사") {
                        copyDiagnosticText(store.export(selection))
                        SelectionToggleButton.update { selecting = false; selection.removeAll() }
                    }
                    .disabled(selection.isEmpty)
                }
            } else {
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .topBarTrailing) {
                    Button("비우기", role: .destructive) { SelectionToggleButton.update { store.clear() } }
                        .foregroundStyle(.red)
                        .disabled(operations.isEmpty)
                }
            }
        }
        .selectionBar(selecting)
    }
    private func row(_ operation: DownloadLogOperation, _ count: (lines: Int, issues: Int)) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(operation.title).font(.headline).lineLimit(2).movesAsOne()
            HStack {
                Text(operation.outcome).foregroundStyle(count.issues > 0 ? Color.orange : Color.secondary)
                Spacer()
                Text(operation.started.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.secondary)
            }.font(.caption)
            Text("상세 \(count.lines)줄 · 오류·재시도 \(count.issues)건").font(.caption).foregroundStyle(.secondary)
            if let summary = operation.summary { Text(summary).font(.subheadline).foregroundStyle(.secondary).lineLimit(2).movesAsOne() }
        }
    }
}

private struct DownloadOperationLogsView: View {
    let id: UUID
    @State private var issuesOnly = false
    @State private var pack = ""
    @State private var copied = false
    private var store: DownloadDiagnostics { .shared }
    private var operation: DownloadLogOperation? { store.operations.first { $0.id == id } }
    var body: some View {
        let entries = store.entries.filter { $0.operationID == id }
        let packs = Set(entries.compactMap(\.pack)).sorted()
        let filtered = entries.filter { (!issuesOnly || $0.isIssue) && (pack.isEmpty || $0.pack == pack) }
        List {
            Section("작업 결과") {
                if let operation {
                    LabeledContent("상태", value: operation.outcome)
                    LabeledContent("시작", value: operation.started.ISO8601Format())
                    if let ended = operation.ended { LabeledContent("종료", value: ended.ISO8601Format()) }
                    if let summary = operation.summary { Text(summary).textSelection(.enabled) }
                } else { Text("기록이 삭제됐어요.") }
            }
            Section {
                Toggle("오류·재시도만 보기", isOn: $issuesOnly)
                if !packs.isEmpty {
                    Picker("팩", selection: $pack) {
                        Text("모든 팩").tag("")
                        ForEach(packs, id: \.self) { Text($0).tag($0) }
                    }
                }
            }
            Section("기술 로그 · \(filtered.count)줄") {
                if filtered.isEmpty { Text("조건에 맞는 기록이 없어요.").foregroundStyle(.secondary) }
                ForEach(filtered) { entry in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(entry.date.ISO8601Format()).font(.caption.monospaced()).foregroundStyle(.secondary)
                        Text(entry.detail).font(.footnote.monospaced()).textSelection(.enabled)
                    }
                    .listRowSeparatorTint(entry.isIssue ? .orange : nil)
                    .contextMenu { Button("이 로그 복사") { copyDiagnosticText(entry.detail) } }
                }
            }
        }
        .navigationTitle(operation?.title ?? "작업 로그")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(copied ? "복사됨" : "복사") {
                    // Export the entire operation, including context hidden by a filter.
                    copyDiagnosticText(store.export([id])); copied = true
                }.disabled(operation == nil)
            }
        }
    }
}

@MainActor private func copyDiagnosticText(_ text: String) {
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
    UIPasteboard.general.string = "StickerBridge \(version) (\(build)) · \(ProcessInfo.processInfo.operatingSystemVersionString)\n" + text
}
