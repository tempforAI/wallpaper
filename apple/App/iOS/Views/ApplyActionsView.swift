import SwiftUI
import WallpaperKit

/// iOS: save to Photos (still, Live Photo or video) and explain how to set it.
struct ApplyActionsView: View {
    let wallpaper: Wallpaper
    let downloaded: DownloadedWallpaper

    @State private var isSaving = false
    @State private var savedMessage: String?
    @State private var errorMessage: String?
    @State private var showGuide = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if wallpaper.kind == .live {
                Button {
                    Task { await saveLivePhoto() }
                } label: {
                    Label("保存为实况照片", systemImage: "livephoto")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Button {
                    Task { await saveVideo() }
                } label: {
                    Label("保存视频", systemImage: "video")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            } else {
                Button {
                    Task { await saveImage() }
                } label: {
                    Label("保存到相册", systemImage: "square.and.arrow.down")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }

            if isSaving {
                ProgressView("正在保存…")
            }

            Button {
                showGuide = true
            } label: {
                Label("如何设为壁纸", systemImage: "questionmark.circle")
            }
            .buttonStyle(.borderless)
        }
        .disabled(isSaving)
        .sheet(isPresented: $showGuide) {
            WallpaperGuideView(kind: wallpaper.kind)
        }
        .alert("已保存", isPresented: Binding(
            get: { savedMessage != nil },
            set: { if !$0 { savedMessage = nil } }
        )) {
            Button("查看设置方法") {
                savedMessage = nil
                showGuide = true
            }
            Button("好", role: .cancel) { savedMessage = nil }
        } message: {
            Text(savedMessage ?? "")
        }
        .errorAlert($errorMessage, title: "保存失败")
    }

    private func saveImage() async {
        guard let url = downloaded.imageURL else {
            errorMessage = PhotoLibraryError.missingFile.errorDescription
            return
        }
        await run(String(localized: "图片已保存到相册")) {
            try await PhotoLibrarySaver.saveImage(at: url)
        }
    }

    private func saveVideo() async {
        guard let url = downloaded.videoURL else {
            errorMessage = PhotoLibraryError.missingFile.errorDescription
            return
        }
        await run(String(localized: "视频已保存到相册")) {
            try await PhotoLibrarySaver.saveVideo(at: url)
        }
    }

    private func saveLivePhoto() async {
        guard let video = downloaded.livePhotoVideoURL ?? downloaded.videoURL else {
            errorMessage = PhotoLibraryError.missingFile.errorDescription
            return
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("LivePhoto", isDirectory: true)
        await run(String(localized: "实况照片已保存到相册")) {
            let pair = try await LivePhotoBuilder.build(fromVideoAt: video, outputDirectory: directory)
            try await PhotoLibrarySaver.saveLivePhoto(pair)
            try? FileManager.default.removeItem(at: pair.imageURL)
            try? FileManager.default.removeItem(at: pair.videoURL)
        }
    }

    private func run(_ success: String, _ work: () async throws -> Void) async {
        isSaving = true
        defer { isSaving = false }
        do {
            try await work()
            savedMessage = success
        } catch {
            errorMessage = ErrorText.message(for: error)
        }
    }
}
