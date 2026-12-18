import SwiftUI
import OrbitKit
import OrbitCore

// MARK: - Large files

public struct LargeFilesView: View {
    public var model: AppModel
    public var palette: OrbitPalette

    public init(model: AppModel, palette: OrbitPalette) {
        self.model = model
        self.palette = palette
    }

    private let typeOrder: [FileKind] = [.all, .video, .image, .audio, .archive, .installer, .diskImage, .document, .other]

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            rangeToolbar
            typeToolbar
            if model.filesScanning && !model.filesLoaded {
                scanningState
            } else if model.filesLoaded && model.visibleFiles.isEmpty {
                emptyState
            } else {
                content
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 22)
        .padding(.bottom, 18)
    }

    // MARK: Header

    private var header: some View {
        PageHeader(title: model.t("files.title"),
                   subtitle: "\(model.t("files.subtitle"))",
                   palette: palette) {
            Button {
                model.rescanFiles()
            } label: {
                HStack(spacing: 6) {
                    if model.filesScanning { ProgressView().controlSize(.small).tint(palette.text) }
                    Text(model.filesScanning ? model.t("files.scanning") : model.t("files.rescan"))
                }
            }
            .buttonStyle(OrbitButtonStyle(kind: .secondary, palette: palette))
            .disabled(model.filesScanning)
        }
    }

    // MARK: Toolbars

    private var rangeToolbar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                Text(model.t("files.range"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.text3)
                    .fixedSize()
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(model.settings.scanRoots, id: \.self) { root in
                            rootTag(root)
                        }
                        Button {
                            model.addScanRootInteractive()
                        } label: {
                            Text(model.t("files.addRoot"))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(palette.violet)
                                .lineLimit(1)
                                .fixedSize()
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(palette.violet.opacity(0.12)))
                                .overlay(Capsule().stroke(palette.violet.opacity(0.32), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 8) {
                Text(model.t("files.threshold"))
                    .font(.system(size: 11))
                    .foregroundStyle(palette.text3)
                Slider(value: Binding(get: { Double(model.thresholdIndex) }, set: { model.setThresholdIndex(Int($0.rounded())) }),
                       in: 0...Double(AppModel.thresholdOptions.count - 1), step: 1)
                    .frame(width: 132)
                    .tint(palette.cyan)
                Text(model.thresholdLabel)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(palette.text)
                    .monospacedDigit()
                    .lineLimit(1)
                    .frame(width: 56, alignment: .trailing)
                Button {
                    model.promptCustomThreshold()
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(palette.text2)
                        .frame(width: 22, height: 22)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(palette.raised2))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(model.t("files.customThreshold"))
                .accessibilityLabel(model.t("files.customThreshold"))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(palette.raised))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(palette.stroke, lineWidth: 1))
    }

    private func rootShortLabel(_ root: String) -> String {
        let home = NSHomeDirectory()
        let p = URL(fileURLWithPath: PathUtil.expand(root)).standardizedFileURL.path
        switch p {
        case home + "/Downloads": return model.t("root.downloads")
        case home + "/Desktop": return model.t("root.desktop")
        case home + "/Documents": return model.t("root.documents")
        case home + "/Movies": return model.t("root.movies")
        case home + "/Music": return model.t("root.music")
        case home + "/Pictures": return model.t("root.pictures")
        case home + "/Library/Caches": return model.t("root.caches")
        case "/Applications": return model.t("root.applications")
        case "/Users/Shared": return model.t("root.shared")
        default:
            let name = URL(fileURLWithPath: p).lastPathComponent
            return name.isEmpty ? p : name
        }
    }

    private func rootTag(_ root: String) -> some View {
        let label = rootShortLabel(root)
        let full = PathUtil.pretty(URL(fileURLWithPath: PathUtil.expand(root)))
        return HStack(spacing: 4) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(palette.text2)
                .lineLimit(1)
                .fixedSize()
            Button {
                model.removeScanRoot(root)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(palette.text3)
                    .padding(1)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(palette.raised2))
        .overlay(Capsule().stroke(palette.stroke, lineWidth: 1))
        .help(full)
    }

    private var typeToolbar: some View {
        HStack(spacing: 10) {
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    Text(model.t("files.type"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(palette.text3)
                    ForEach(typeOrder, id: \.self) { kind in
                        let active = kind == .all ? model.activeTypes.isEmpty : model.activeTypes.contains(kind)
                        OrbitChip(text: L10n.kind(kind, model.lang), active: active, palette: palette) {
                            model.toggleType(kind)
                        }
                    }
                }
            }
            .scrollIndicators(.hidden)
            Spacer(minLength: 8)
            sortMenu
            OrbitSegmented(options: [(FileViewMode.treemap, model.t("files.treemap")), (FileViewMode.list, model.t("files.list"))],
                           selection: Binding(get: { model.fileView }, set: { model.fileView = $0 }),
                           palette: palette)
                .fixedSize()
        }
    }

    private var sortMenu: some View {
        Menu {
            ForEach(FileSort.allCases, id: \.self) { s in
                Button {
                    model.fileSort = s
                } label: {
                    if model.fileSort == s {
                        Label(model.t("sort.\(s.rawValue)"), systemImage: "checkmark")
                    } else {
                        Text(model.t("sort.\(s.rawValue)"))
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(palette.text3)
                Text(model.t("sort.\(model.fileSort.rawValue)"))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(palette.text2)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(palette.text3)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(palette.raised))
            .overlay(Capsule().stroke(palette.stroke, lineWidth: 1))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("\(model.t("sort.label")): \(model.t("sort.\(model.fileSort.rawValue)"))")
    }

    // MARK: States

    private var scanningState: some View {
        VStack(spacing: 14) {
            Spacer()
            ZStack {
                OrbitRing(segments: [], total: 1, usedFraction: 0, scanning: true,
                          progress: 0.4, size: 150, palette: palette, reduceMotion: model.settings.reduceMotion)
                Text("\(model.filesProgressScanned)")
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(palette.text)
            }
            Text(model.t("files.scanning"))
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(palette.text)
            Text("\(model.filesProgressScanned) · \(model.t("dash.items")) \(model.filesProgressFound)")
                .font(.system(size: 11.5))
                .foregroundStyle(palette.text2)
                .monospacedDigit()
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .glassCard(palette: palette)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "externaldrive")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(palette.text3)
            Text(String(format: model.t("files.empty"), ByteFormat.size(model.settings.thresholdBytes)))
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(palette.text)
            Text(model.filesLoaded && model.files.isEmpty ? String(format: model.t("files.filteredNote"), ByteFormat.size(model.settings.thresholdBytes)) : model.t("files.emptyFilter"))
                .font(.system(size: 11.5))
                .foregroundStyle(palette.text2)
            if model.thresholdIndex > 0 {
                Button {
                    model.setThresholdIndex(model.thresholdIndex - 1)
                } label: {
                    Text(model.t("files.emptyBtn"))
                }
                .buttonStyle(OrbitButtonStyle(kind: .secondary, palette: palette))
            }
            if !model.selectedFileIDs.isEmpty {
                Button {
                    model.clearFileSelection()
                } label: { Text(model.t("files.clear")) }
                    .buttonStyle(OrbitButtonStyle(kind: .smallGhost, palette: palette))
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .glassCard(palette: palette)
    }

    // MARK: Content

    private var content: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !model.filesUnreadable.isEmpty {
                unreadableBanner
            }
            if model.fileView == .treemap {
                HStack(alignment: .top, spacing: 14) {
                    treemapCard
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    VStack(spacing: 10) {
                        batchBar
                        fileListCard
                    }
                    .frame(width: 404)
                }
                .frame(maxHeight: .infinity)
            } else {
                VStack(spacing: 10) {
                    batchBar
                    fileListCard
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            scanFooter
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var unreadableBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.trianglebadge.exclamationmark")
                .font(.system(size: 11))
                .foregroundStyle(palette.amber)
            Text(String(format: model.t("files.unreadable"), model.filesUnreadable.count))
                .font(.system(size: 11.5))
                .foregroundStyle(palette.amber)
            Spacer(minLength: 6)
            Button {
                model.openSystemSettingsFullDiskAccess()
            } label: {
                Text(model.t("files.fdaBtn"))
            }
            .buttonStyle(OrbitButtonStyle(kind: .small, palette: palette))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.amber.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(palette.amber.opacity(0.26), lineWidth: 1))
    }

    private var treemapCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(model.t("files.treemapTitle"))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(palette.text)
                Spacer()
                Text(model.t("files.treemapHint"))
                    .font(.system(size: 11))
                    .foregroundStyle(palette.text3)
            }
            TreemapView(files: model.visibleFiles, selectedIDs: model.selectedFileIDs, palette: palette) { file in
                model.toggleFile(file.id)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .glassCard(palette: palette, padding: 14)
    }

    private var batchStats: some View {
        (
            Text(model.t("files.selected") + " ")
            + Text("\(model.selectedFiles.count)").foregroundColor(palette.text).fontWeight(.semibold)
            + Text(" \(model.t("history.items")) · \(model.t("files.willRelease")) ")
            + Text(ByteFormat.size(model.selectedFilesBytes)).foregroundColor(palette.amber).fontWeight(.semibold)
        )
        .font(.system(size: 12))
        .foregroundStyle(palette.text2)
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    private var batchButtons: some View {
        HStack(spacing: 6) {
            Button {
                model.clearFileSelection()
            } label: {
                Text(model.t("files.clear"))
            }
            .buttonStyle(OrbitButtonStyle(kind: .small, palette: palette))
            .disabled(model.selectedFileIDs.isEmpty)
            .opacity(model.selectedFileIDs.isEmpty ? 0.5 : 1)

            Button {
                model.requestDeleteFiles()
            } label: {
                Text(model.canExecute ? (model.selectedFiles.isEmpty ? model.t("files.delete") : "\(model.t("files.delete")) · \(ByteFormat.size(model.selectedFilesBytes))") : model.t("files.buy"))
            }
            .buttonStyle(OrbitButtonStyle(kind: model.canExecute ? .danger : .secondary, palette: palette))
            .disabled(model.selectedFiles.isEmpty)
            .opacity(model.selectedFiles.isEmpty ? 0.5 : 1)
        }
        .fixedSize()
    }

    private var batchBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                batchStats
                Spacer(minLength: 4)
                batchButtons
            }
            VStack(alignment: .leading, spacing: 8) {
                batchStats
                HStack(spacing: 6) {
                    Spacer(minLength: 0)
                    batchButtons
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .glassCard(palette: palette, radius: OrbitMetrics.blockRadius, padding: 0)
    }

    private var fileListCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.fileView == .list {
                HStack(spacing: 10) {
                    Text(model.t("files.col.name")).frame(maxWidth: .infinity, alignment: .leading)
                    Text(model.t("files.col.modified")).frame(width: 92, alignment: .trailing)
                    Text(model.t("files.col.size")).frame(width: 72, alignment: .trailing)
                }
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(palette.text3)
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 4)
            }
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(model.visibleFiles) { file in
                        fileRow(file)
                    }
                }
                .padding(6)
            }
            .scrollIndicators(.hidden)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .glassCard(palette: palette, padding: 0)
    }

    private func tagColor(_ tag: LargeFileTag) -> Color {
        switch tag {
        case .stale: return palette.amber
        case .rebuildable: return palette.cyan
        case .installer: return palette.violet
        case .onlyCloud: return palette.text2
        case .appBundle: return palette.text3
        case .sharedBlocks: return palette.magenta
        }
    }

    private func fileRow(_ file: LargeFile) -> some View {
        let selected = model.selectedFileIDs.contains(file.id)
        let selectable = file.isSelectable
        return HStack(spacing: 10) {
            OrbitCheckbox(isOn: selected, disabled: !selectable, palette: palette) {
                model.toggleFile(file.id)
            }
            KindTile(kind: file.kind, size: 32, palette: palette)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(file.name)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(selectable ? palette.text : palette.text2)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .layoutPriority(1)
                    ForEach(file.tags, id: \.self) { tag in
                        OrbitTag(text: tagText(tag), color: tagColor(tag), palette: palette)
                            .fixedSize()
                    }
                }
                Text(metaLine(file))
                    .font(.system(size: 10.5))
                    .foregroundStyle(palette.text3)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 6)
            if model.fileView == .list {
                Text(file.modifiedAt.map { DateText.day($0) } ?? "—")
                    .font(.system(size: 10.5))
                    .foregroundStyle(palette.text3)
                    .monospacedDigit()
                    .lineLimit(1)
                    .frame(width: 92, alignment: .trailing)
            }
            Text(ByteFormat.size(file.size))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(palette.text)
                .monospacedDigit()
                .fixedSize()
            Button {
                model.revealInFinder(file.url)
            } label: {
                Image(systemName: "folder")
                    .font(.system(size: 11))
                    .foregroundStyle(palette.text3)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(model.t("files.reveal"))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(selected ? palette.violet.opacity(0.12) : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture { model.toggleFile(file.id) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(file.name), \(ByteFormat.size(file.size))")
        .accessibilityValue(selected ? model.t("files.selected") : "")
    }

    private func tagText(_ tag: LargeFileTag) -> String {
        switch tag {
        case .stale: return model.t("files.tag.stale")
        case .rebuildable: return model.t("files.tag.rebuildable")
        case .installer: return model.t("files.tag.installer")
        case .onlyCloud: return model.t("files.tag.onlyCloud")
        case .appBundle: return model.t("files.tag.appBundle")
        case .sharedBlocks: return model.t("files.tag.sharedBlocks")
        }
    }

    private func metaLine(_ file: LargeFile) -> String {
        var parts: [String] = [file.parentPath]
        if let acc = file.accessedAt {
            parts.append("\(model.t("files.col.accessed")) \(DateText.relative(acc, language: model.lang))")
        }
        if file.tags.contains(.onlyCloud) { parts.append(model.t("files.tag.onlyCloud")) }
        return parts.joined(separator: " · ")
    }

    private var scanFooter: some View {
        HStack(spacing: 8) {
            if model.filesScanning {
                ProgressView().controlSize(.mini)
                Text("\(model.filesProgressScanned) · \(model.t("dash.items")) \(model.filesProgressFound)")
                    .font(.system(size: 10.5))
                    .foregroundStyle(palette.text2)
                    .monospacedDigit()
            } else {
                Text(model.tf("files.scanSummary", model.filesScannedCount, model.files.count, model.filesElapsed))
                    .font(.system(size: 10.5))
                    .foregroundStyle(palette.text3)
                Text("· \(model.thresholdLabel) · \(ByteFormat.size(model.visibleFilesBytes)) · \(model.visibleFiles.count) \(model.t("history.items"))")
                    .font(.system(size: 10.5))
                    .foregroundStyle(palette.text3)
            }
            Spacer()
        }
        .padding(.horizontal, 2)
    }
}
