import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import WallpaperKit

/// A file picked from Photos, copied into the temporary directory.
struct PickedFile: Transferable, Sendable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            try PickedFile(copying: received.file)
        }
        FileRepresentation(importedContentType: .image) { received in
            try PickedFile(copying: received.file)
        }
    }

    init(copying source: URL) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Picked", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let ext = source.pathExtension.isEmpty ? "dat" : source.pathExtension
        let destination = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
        try FileManager.default.copyItem(at: source, to: destination)
        url = destination
    }
}

/// 发布: pick an image or video, describe it, set access and price, upload.
struct UploadView: View {
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var session: SessionStore
    @EnvironmentObject private var purchases: PurchaseManager
    @StateObject private var model: UploadViewModel
    @State private var pickerItem: PhotosPickerItem?
    @State private var showFileImporter = false
    @State private var isLoadingPick = false

    init(service: any WallpaperService) {
        _model = StateObject(wrappedValue: UploadViewModel(service: service))
    }

    var body: some View {
        Group {
            if session.isLoggedIn {
                form
            } else {
                ContentUnavailableView {
                    Label("登录后发布壁纸", systemImage: "square.and.arrow.up")
                } description: {
                    Text("分享你的作品，设置免费、会员或付费下载")
                } actions: {
                    Button("登录") { env.isLoginPresented = true }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .navigationTitle("发布")
        .task { await model.loadOptions() }
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task { await loadPicked(item) }
        }
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.image, .movie]) { result in
            switch result {
            case let .success(url):
                Task { await importFile(url) }
            case let .failure(error):
                model.errorMessage = ErrorText.message(for: error)
            }
        }
        .errorAlert($model.errorMessage)
    }

    private var form: some View {
        Form {
            Section("文件") {
                mediaPreview
                HStack {
                    PhotosPicker(selection: $pickerItem, matching: .any(of: [.images, .videos])) {
                        Label("从相册选择", systemImage: "photo.on.rectangle")
                    }
                    Spacer()
                    Button {
                        showFileImporter = true
                    } label: {
                        Label("从文件选择", systemImage: "folder")
                    }
                }
                .disabled(model.isPublishing)
                Text("支持 JPEG / PNG / HEIC 图片，MP4 / MOV 视频（动态壁纸建议 3–10 秒）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("信息") {
                TextField("标题", text: $model.title)
                TextField("描述", text: $model.details, axis: .vertical)
                    .lineLimit(2...6)
                TextField("标签，用逗号或空格分隔", text: $model.tagsText)
                if !model.tags.isEmpty {
                    Text(model.tags.map { "#\($0)" }.joined(separator: " "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Picker("分类", selection: $model.categoryId) {
                    Text("未分类").tag(String?.none)
                    ForEach(model.categories) { category in
                        Text(category.name).tag(String?.some(category.id))
                    }
                }
                Picker("类型", selection: $model.kind) {
                    ForEach(model.availableKinds) { kind in
                        Text(kind.title).tag(kind)
                    }
                }
            }

            Section {
                Picker("下载权限", selection: $model.access) {
                    ForEach(AccessLevel.allCases) { level in
                        Text(level.title).tag(level)
                    }
                }
                if model.access == .paid {
                    Picker("价格", selection: $model.priceTier) {
                        ForEach(model.tiers) { tier in
                            Text(purchases.displayPrice(appleProductId: tier.appleProductId, amountCents: tier.amountCents, currency: tier.currency))
                                .tag(String?.some(tier.id))
                        }
                    }
                }
            } header: {
                Text("权限与价格")
            } footer: {
                Text("付费壁纸的收益扣除商店手续费和平台分成后计入「创作收益」。作品需审核通过后公开。")
            }

            Section {
                if model.isPublishing {
                    VStack(alignment: .leading, spacing: 6) {
                        ProgressView(value: model.progress)
                        Text(model.stage ?? String(localized: "正在上传…"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Button {
                    Task { await publish() }
                } label: {
                    Text("发布").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!model.canPublish)
            }
        }
        .formStyle(.grouped)
        .alert("已提交审核", isPresented: Binding(
            get: { model.published != nil },
            set: { if !$0 { model.acknowledgePublished() } }
        )) {
            Button("好") { model.acknowledgePublished() }
        } message: {
            Text("审核通过后会出现在首页，可在「我的作品」查看进度。")
        }
    }

    @ViewBuilder
    private var mediaPreview: some View {
        if model.isPreparing || isLoadingPick {
            HStack {
                ProgressView()
                Text("正在处理文件…").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 120)
        } else if let media = model.media {
            HStack(alignment: .top, spacing: 12) {
                if let thumbnail = model.thumbnail {
                    Image(decorative: thumbnail, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: 160, maxHeight: 200)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(media.isVideo ? "视频" : "图片").font(.headline)
                    Text("\(media.width) × \(media.height)")
                    if let duration = Formatters.duration(milliseconds: media.durationMs) {
                        Text(duration)
                    }
                    Text(DiskUsage.formatted(media.sizeBytes))
                    Button(role: .destructive) {
                        model.clearMedia()
                        pickerItem = nil
                    } label: {
                        Label("移除", systemImage: "xmark.circle")
                    }
                    .buttonStyle(.borderless)
                    .disabled(model.isPublishing)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        } else {
            Text("还没有选择文件")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 80)
        }
    }

    private func loadPicked(_ item: PhotosPickerItem) async {
        isLoadingPick = true
        defer { isLoadingPick = false }
        do {
            guard let picked = try await item.loadTransferable(type: PickedFile.self) else {
                model.errorMessage = String(localized: "无法读取所选文件")
                return
            }
            await model.prepare(fileAt: picked.url)
        } catch {
            model.errorMessage = String(localized: "无法读取所选文件：\(error.localizedDescription)")
        }
    }

    private func importFile(_ url: URL) async {
        do {
            let copy = try MediaProcessor.importCopy(of: url)
            await model.prepare(fileAt: copy)
        } catch {
            model.errorMessage = ErrorText.message(for: error)
        }
    }

    private func publish() async {
        guard env.requireLogin() else { return }
        await model.publish()
    }
}
