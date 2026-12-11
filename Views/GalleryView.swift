import Photos
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

private enum GalleryFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case rawOnly = "RAW"
    case jpegOnly = "JPEG"

    var id: String { rawValue }

    var localizedTitle: String {
        L(rawValue)
    }

    var symbol: String {
        switch self {
        case .all: return "photo.stack"
        case .rawOnly: return "r.square"
        case .jpegOnly: return "photo"
        }
    }
}

struct GalleryView: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var storageManager = ExternalStorageManager()
    @StateObject private var cameraManager = CameraConnectionManager.shared
    @StateObject private var photoLibrary = PhotoLibraryManager.shared
    @StateObject private var recentExports = RecentExportsStore.shared
    @State private var selectedRecentExport: RecentExportItem?
    @StateObject private var storeManager = StoreManager.shared
    @State private var isShowingFolderPicker = false
    @State private var isShowingPaywall = false
    @State private var isShowingLayoutCollage = false
    @State private var navigationPath = NavigationPath()

    // Independent filter states for Home (iPhone Photos) vs External (Camera / SD Card)
    @State private var homeFilter: GalleryFilter = .all
    @State private var externalFilter: GalleryFilter = .all

    // Batch selection state (Export to Photos & Delete for External Camera / SD Card view)
    @State private var isSelectionMode = false
    @State private var selectedForDeletion = Set<URL>()
    @State private var isShowingBatchDeleteConfirm = false
    @State private var isShowingBatchExportConfirm = false
    @State private var isDeletingBatch = false
    @State private var isExportingBatch = false
    @State private var batchExportCompleted = 0
    @State private var batchExportTotal = 0
    @State private var batchExportToast: String?
    @State private var batchExportTask: Task<Void, Never>?

    private let accentOrange = Color(red: 0.98, green: 0.54, blue: 0.20)
    private let bgTop = Color(red: 0.08, green: 0.08, blue: 0.095)
    private let bgBottom = Color(red: 0.03, green: 0.03, blue: 0.04)

    private let columns = [
        GridItem(.flexible(), spacing: 1.5),
        GridItem(.flexible(), spacing: 1.5),
        GridItem(.flexible(), spacing: 1.5)
    ]

    // MARK: - Source State

    private var isUsingCamera: Bool {
        cameraManager.isViewingCamera
    }

    private var isUsingExternalStorage: Bool {
        !isUsingCamera && (storageManager.selectedFolderURL != nil || !storageManager.photos.isEmpty)
    }

    /// True when the user has drilled into an external USB-C Camera or SD Card folder.
    private var isViewingExternalSource: Bool {
        isUsingCamera || isUsingExternalStorage
    }

    private var isStreamingExternalPhotos: Bool {
        (cameraManager.isViewingCamera && cameraManager.isCatalogLoading) || storageManager.isScanning
    }

    private var externalPhotos: [RAWPhotoItem] {
        isUsingCamera ? cameraManager.photos : storageManager.photos
    }

    private var filteredExternalPhotos: [RAWPhotoItem] {
        filter(externalPhotos, by: externalFilter)
    }

    private var filteredHomePhotos: [RAWPhotoItem] {
        filter(photoLibrary.photos, by: homeFilter)
    }

    private var externalSourceTitle: String {
        if isUsingCamera {
            return cameraManager.connectedCameraName ?? L("相機")
        }
        return storageManager.selectedFolderURL?.lastPathComponent ?? L("記憶卡")
    }

    private var shouldMonitorCardConnection: Bool {
        !isViewingExternalSource && scenePhase == .active
    }

    private var activeErrorMessage: String? {
        cameraManager.errorMessage ?? storageManager.errorMessage
    }

    private func filter(_ items: [RAWPhotoItem], by filter: GalleryFilter) -> [RAWPhotoItem] {
        switch filter {
        case .all: return items
        case .rawOnly: return items.filter(\.isRAW)
        case .jpegOnly: return items.filter { !$0.isRAW }
        }
    }

    // MARK: - Body

    var body: some View {
        NavigationStack(path: $navigationPath) {
            ZStack {
                LinearGradient(
                    colors: [bgTop, bgBottom],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()

                if isViewingExternalSource {
                    externalPhotoGridView
                } else {
                    studioHomeView
                }
            }
            .navigationTitle(isViewingExternalSource ? externalSourceTitle : "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(isViewingExternalSource ? .visible : .hidden, for: .navigationBar)
            .navigationDestination(for: RAWPhotoItem.self) { item in
                EditorView(item: item) { target in
                    await deleteItems([target])
                }
            }
            .toolbar {
                if isViewingExternalSource {
                    ToolbarItem(placement: .topBarLeading) {
                        if isSelectionMode {
                            Button("取消") {
                                exitSelectionMode()
                            }
                            .foregroundStyle(.white)
                        } else {
                            Button {
                                exitSelectionMode()
                                externalFilter = .all
                                cameraManager.closeCameraView()
                                storageManager.releaseCurrentFolder()
                                storageManager.refreshCardConnectionStatus()
                            } label: {
                                Image(systemName: "chevron.left")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(.white)
                            }
                        }
                    }

                    ToolbarItem(placement: .principal) {
                        HStack(spacing: 6) {
                            Text(isSelectionMode ? LF("已選 %d 張", selectedForDeletion.count) : externalSourceTitle)
                                .font(.system(size: 15, weight: .semibold))
                                .lineLimit(1)
                            if !isSelectionMode && isStreamingExternalPhotos && !filteredExternalPhotos.isEmpty {
                                ProgressView()
                                    .controlSize(.mini)
                                    .tint(.white.opacity(0.65))
                                    .frame(width: 14, height: 14)
                            }
                        }
                    }

                    ToolbarItem(placement: .topBarTrailing) {
                        if isSelectionMode {
                            let allVisibleURLs = Set(filteredExternalPhotos.map(\.url))
                            let allSelected = !allVisibleURLs.isEmpty && allVisibleURLs.isSubset(of: selectedForDeletion)
                            Button(allSelected ? L("取消全選") : L("全選")) {
                                UISelectionFeedbackGenerator().selectionChanged()
                                if allSelected {
                                    selectedForDeletion.subtract(allVisibleURLs)
                                } else {
                                    selectedForDeletion.formUnion(allVisibleURLs)
                                }
                            }
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.white)
                        } else {
                            HStack(spacing: 14) {
                                Button("選取") {
                                    UISelectionFeedbackGenerator().selectionChanged()
                                    isSelectionMode = true
                                }
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(.white)

                                Button {
                                    isShowingFolderPicker = true
                                } label: {
                                    Image(systemName: "sdcard")
                                        .font(.system(size: 15, weight: .medium))
                                        .foregroundStyle(.white.opacity(0.85))
                                }
                            }
                        }
                    }
                }
            }
            .onAppear {
                photoLibrary.requestAccessAndLoadIfNeeded()
                cameraManager.startMonitoring()
                storageManager.refreshCardConnectionStatus()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    photoLibrary.requestAccessAndLoadIfNeeded()
                    cameraManager.startMonitoring()
                    storageManager.refreshCardConnectionStatus()
                }
            }
            .task(id: shouldMonitorCardConnection) {
                guard shouldMonitorCardConnection else { return }
                while !Task.isCancelled {
                    cameraManager.syncDevicesFromBrowser()
                    await storageManager.refreshCardConnectionStatusAsync()
                    try? await Task.sleep(for: .seconds(1.2))
                }
            }
            .fileImporter(
                isPresented: $isShowingFolderPicker,
                allowedContentTypes: [.folder],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    if let folderURL = urls.first {
                        exitSelectionMode()
                        externalFilter = .all
                        cameraManager.closeCameraView()
                        storageManager.selectFolder(folderURL)
                    }
                case .failure(let error):
                    storageManager.errorMessage = LF("選取資料夾失敗：%@", error.localizedDescription)
                }
            }
            .confirmationDialog(
                LF("匯出這 %d 張照片至相簿？", selectedForDeletion.count),
                isPresented: $isShowingBatchExportConfirm,
                titleVisibility: .visible
            ) {
                Button(LF("匯出 %d 張至相簿", selectedForDeletion.count)) {
                    startBatchExport()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text(L("JPEG 將無損原檔存入相簿，RAW 將以全解析度 JPEG 匯出至相簿。"))
            }
            .confirmationDialog(
                LF("永久刪除這 %d 個檔案？", selectedForDeletion.count),
                isPresented: $isShowingBatchDeleteConfirm,
                titleVisibility: .visible
            ) {
                Button(LF("永久刪除 %d 個原檔", selectedForDeletion.count), role: .destructive) {
                    let itemsToDelete = externalPhotos.filter { selectedForDeletion.contains($0.url) }
                    Task {
                        isDeletingBatch = true
                        defer { isDeletingBatch = false }
                        let ok = await deleteItems(itemsToDelete)
                        if ok {
                            UINotificationFeedbackGenerator().notificationOccurred(.success)
                            exitSelectionMode()
                        }
                    }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text(isUsingCamera
                     ? L("將直接從相機記憶卡永久刪除所選原檔，刪除後無法復原。")
                     : L("將直接從記憶卡永久刪除所選原檔，刪除後無法復原。"))
            }
            .alert("提示", isPresented: Binding(
                get: { activeErrorMessage != nil },
                set: {
                    if !$0 {
                        cameraManager.errorMessage = nil
                        storageManager.errorMessage = nil
                    }
                }
            )) {
                Button("確定", role: .cancel) {}
            } message: {
                Text(activeErrorMessage ?? "")
            }
            .sheet(isPresented: $isShowingPaywall) {
                PaywallView()
            }
            .fullScreenCover(isPresented: $isShowingLayoutCollage) {
                LayoutCollageView()
            }
        }
    }

    // MARK: - Unified Studio Home (Full Hero Card + Recent Exports + Live iPhone Photo Library)

    private var studioHomeView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // Layer 1: Brand Header (Approved Geometric Aperture Logo + RawDirect)
                HStack(spacing: 12) {
                    Image("BrandLogo")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 40, height: 40)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(Color.white.opacity(0.14), lineWidth: 0.5)
                        )

                    Text("RawDirect")
                        .font(.system(size: 24, weight: .bold))
                        .tracking(-0.4)
                        .foregroundStyle(.white)

                    Spacer()

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        isShowingLayoutCollage = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "rectangle.split.1x2")
                                .font(.system(size: 10.5, weight: .semibold))
                            Text(L("排版"))
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .foregroundStyle(.white.opacity(0.9))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.09), in: Capsule())
                        .overlay(
                            Capsule().stroke(Color.white.opacity(0.15), lineWidth: 0.6)
                        )
                    }
                    .buttonStyle(.plain)

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        isShowingPaywall = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: storeManager.isPro ? "checkmark.seal.fill" : "sparkles")
                                .font(.system(size: 10.5, weight: .bold))
                            Text("PRO")
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                        }
                        .foregroundStyle(storeManager.isPro ? accentOrange : .white.opacity(0.88))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            storeManager.isPro ? accentOrange.opacity(0.14) : Color.white.opacity(0.09),
                            in: Capsule()
                        )
                        .overlay(
                            Capsule()
                                .stroke(
                                    storeManager.isPro ? accentOrange.opacity(0.35) : Color.white.opacity(0.15),
                                    lineWidth: 0.6
                                )
                        )
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 20)
                .padding(.top, 14)

                // Layer 2: Full-Size Flagship Hero Camera / SD Card
                heroExternalCard
                    .padding(.horizontal, 20)
                    .animation(.easeInOut(duration: 0.25), value: storageManager.isCardConnected)
                    .animation(.easeInOut(duration: 0.25), value: cameraManager.isCameraConnected)

                // Layer 3: Recent Exports Horizontal Filmstrip (shown when user has exported photos)
                if !recentExports.items.isEmpty {
                    recentExportsSection
                        .padding(.horizontal, 20)
                }

                // Layer 4: Live iPhone Photo Library Grid
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 6) {
                        Text("手機相簿")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.9))
                            .lineLimit(1)
                            .layoutPriority(1)

                        if photoLibrary.isAuthorized && photoLibrary.totalPhotoCount > 0 {
                            Text("\(photoLibrary.totalPhotoCount)")
                                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.42))
                                .lineLimit(1)
                        }

                        Spacer(minLength: 4)

                        if photoLibrary.isAuthorized {
                            Button {
                                UISelectionFeedbackGenerator().selectionChanged()
                                photoLibrary.toggleFavoritesOnly()
                            } label: {
                                HStack(spacing: 3.5) {
                                    Image(systemName: photoLibrary.favoritesOnly ? "heart.fill" : "heart")
                                        .font(.system(size: 10.5, weight: .semibold))
                                    Text(L("最愛"))
                                        .font(.system(size: 11, weight: .medium))
                                        .lineLimit(1)
                                }
                                .fixedSize(horizontal: true, vertical: false)
                                .foregroundStyle(photoLibrary.favoritesOnly ? Color(red: 1.0, green: 0.36, blue: 0.42) : .white.opacity(0.7))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(
                                    photoLibrary.favoritesOnly ? Color.red.opacity(0.18) : Color.white.opacity(0.08),
                                    in: Capsule()
                                )
                            }
                            .buttonStyle(.plain)

                            Button {
                                UISelectionFeedbackGenerator().selectionChanged()
                                photoLibrary.toggleSortOrder()
                            } label: {
                                HStack(spacing: 3.5) {
                                    Image(systemName: "arrow.up.arrow.down")
                                        .font(.system(size: 10, weight: .semibold))
                                    Text(photoLibrary.newestFirst ? L("最新") : L("最舊"))
                                        .font(.system(size: 11, weight: .medium))
                                        .lineLimit(1)
                                }
                                .fixedSize(horizontal: true, vertical: false)
                                .foregroundStyle(.white.opacity(0.75))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.white.opacity(0.08), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }

                        if photoLibrary.authorizationStatus == .limited {
                            Button("管理相片") {
                                presentLimitedPhotoPicker()
                            }
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.white.opacity(0.75))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(.white.opacity(0.08), in: Capsule())
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 8)
                    .contentShape(Rectangle())
                    .zIndex(2)

                    if photoLibrary.isAuthorized {
                        filterBarView(
                            items: photoLibrary.photos,
                            showCounts: false,
                            selection: $homeFilter
                        )
                        .zIndex(2)

                        if photoLibrary.isLoading && photoLibrary.photos.isEmpty {
                            HStack(spacing: 10) {
                                ProgressView()
                                    .tint(.white.opacity(0.7))
                                Text("正在載入相簿…")
                                    .font(.system(size: 13))
                                    .foregroundStyle(.white.opacity(0.5))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 44)
                        } else if filteredHomePhotos.isEmpty {
                            VStack(spacing: 8) {
                                Image(systemName: homeFilter.symbol)
                                    .font(.system(size: 24, weight: .light))
                                    .foregroundStyle(.white.opacity(0.3))
                                Text(homeFilter == .all ? L("相簿內尚無照片") : LF("沒有符合「%@」的照片", homeFilter.localizedTitle))
                                    .font(.system(size: 13.5, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.55))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 44)
                        } else {
                            LazyVGrid(columns: columns, spacing: 1.5) {
                                ForEach(filteredHomePhotos) { item in
                                    NavigationLink(value: item) {
                                        RAWThumbnailCell(
                                            item: item,
                                            isSelectionMode: false,
                                            isSelected: false
                                        )
                                    }
                                    .buttonStyle(.plain)
                                    .onAppear {
                                        photoLibrary.loadMoreIfNeeded(currentItem: item)
                                    }
                                }
                            }
                            .padding(.top, 1.5)

                            if photoLibrary.isLoadingMore {
                                HStack(spacing: 8) {
                                    ProgressView()
                                        .controlSize(.small)
                                        .tint(.white.opacity(0.6))
                                    Text("載入更多照片…")
                                        .font(.system(size: 12))
                                        .foregroundStyle(.white.opacity(0.45))
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 16)
                            }
                        }
                    } else {
                        photoPermissionPromptView
                            .padding(.vertical, 36)
                    }
                }
            }
            .padding(.bottom, 20)
        }
    }

    private var heroExternalCard: some View {
        let isCameraReady = cameraManager.isCameraConnected
        let isSDReady = storageManager.isCardConnected
        let connected = isCameraReady || isSDReady
        let deviceName = isCameraReady
            ? (cameraManager.connectedCameraName ?? L("數位相機"))
            : (storageManager.connectedCardName ?? L("記憶卡"))

        return ZStack(alignment: .topTrailing) {
            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                exitSelectionMode()
                externalFilter = .all
                if isCameraReady {
                    storageManager.releaseCurrentFolder()
                    cameraManager.openConnectedCamera()
                } else {
                    cameraManager.closeCameraView()
                    Task {
                        let opened = await storageManager.openConnectedCardIfAvailable()
                        if !opened {
                            isShowingFolderPicker = true
                        }
                    }
                }
            } label: {
                VStack(alignment: .leading, spacing: 20) {
                    // Live Connection Status LED Pill
                    HStack(spacing: 7) {
                        Circle()
                            .fill(connected ? Color.green : Color.white.opacity(0.28))
                            .frame(width: 8, height: 8)
                            .shadow(color: connected ? Color.green.opacity(0.75) : .clear, radius: 5)

                        Text(connected ? LF("已連接・%@", deviceName) : L("等待連接相機或記憶卡"))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(connected ? .white.opacity(0.92) : .white.opacity(0.5))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(
                        (connected ? Color.green.opacity(0.14) : Color.white.opacity(0.06)),
                        in: Capsule()
                    )
                    .overlay(
                        Capsule()
                            .stroke(connected ? Color.green.opacity(0.35) : Color.white.opacity(0.1), lineWidth: 0.5)
                    )

                    // Center Visual Emblem + Title
                    HStack(alignment: .bottom) {
                        VStack(alignment: .leading, spacing: 6) {
                            if isCameraReady {
                                Image(systemName: "camera.fill")
                                    .font(.system(size: 30, weight: .light))
                                    .foregroundStyle(accentOrange)
                                    .padding(.bottom, 2)
                            } else if isSDReady {
                                Image(systemName: "sdcard.fill")
                                    .font(.system(size: 32, weight: .light))
                                    .foregroundStyle(accentOrange)
                                    .padding(.bottom, 2)
                            } else {
                                HStack(spacing: 10) {
                                    Image(systemName: "camera")
                                        .font(.system(size: 26, weight: .light))
                                    Image(systemName: "sdcard")
                                        .font(.system(size: 26, weight: .light))
                                }
                                .foregroundStyle(.white.opacity(0.82))
                                .padding(.bottom, 2)
                            }

                            Text(isCameraReady ? L("開啟相機照片") : (isSDReady ? L("開啟記憶卡") : L("連接相機或記憶卡")))
                                .font(.system(size: 22, weight: .bold))
                                .foregroundStyle(.white)

                            Text(isCameraReady
                                 ? L("點擊直接讀取相機照片，零複製挑圖與調色")
                                 : (isSDReady
                                    ? L("點擊直接進入照片網格，零複製挑圖與調色")
                                    : L("接上 USB-C 相機將自動偵測，或點擊選取記憶卡資料夾")))
                                .font(.system(size: 13))
                                .foregroundStyle(.white.opacity(0.55))
                                .lineSpacing(2)
                        }

                        Spacer(minLength: 8)

                        ZStack {
                            Circle()
                                .fill(connected ? Color.white : Color.white.opacity(0.12))
                                .frame(width: 40, height: 40)
                            Image(systemName: "arrow.right")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(connected ? .black : .white)
                        }
                    }
                }
                .padding(22)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    ZStack {
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color(red: 0.14, green: 0.14, blue: 0.16),
                                        Color(red: 0.08, green: 0.08, blue: 0.10)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )

                        RadialGradient(
                            colors: [
                                (connected ? Color.green : accentOrange).opacity(0.14),
                                Color.clear
                            ],
                            center: .topLeading,
                            startRadius: 10,
                            endRadius: 220
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    }
                    .overlay(
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .stroke(
                                LinearGradient(
                                    colors: [.white.opacity(0.22), .white.opacity(0.05)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 0.9
                            )
                    )
                )
                .shadow(color: .black.opacity(0.38), radius: 16, y: 8)
            }
            .buttonStyle(ScalePressButtonStyle())

            // Subtle corner folder button when connected so user can switch SD folders anytime
            if connected {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    isShowingFolderPicker = true
                } label: {
                    Image(systemName: "folder")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(0.65))
                        .frame(width: 34, height: 34)
                        .background(.white.opacity(0.08), in: Circle())
                }
                .padding(16)
                .accessibilityLabel("切換資料夾")
            }
        }
    }

    private var recentExportsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("最近匯出成品")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.78))
                Spacer()
                Text(LF("%d 張", recentExports.items.count))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.38))
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(recentExports.items) { entry in
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            selectedRecentExport = entry
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Group {
                                    if let img = recentExports.thumbnailImage(for: entry) {
                                        Image(uiImage: img)
                                            .resizable()
                                            .scaledToFill()
                                    } else {
                                        Color(white: 0.12)
                                    }
                                }
                                .frame(width: 104, height: 78)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .contentShape(Rectangle())
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .stroke(Color.white.opacity(0.1), lineWidth: 0.5)
                                )

                                Text(entry.originalFileName)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.white.opacity(0.48))
                                    .lineLimit(1)
                                    .frame(width: 104, alignment: .leading)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .fullScreenCover(item: $selectedRecentExport) { entry in
                RecentExportPreviewView(
                    entry: entry,
                    image: recentExports.thumbnailImage(for: entry)
                )
            }
        }
    }

    private var photoPermissionPromptView: some View {
        let isDenied = photoLibrary.authorizationStatus == .denied || photoLibrary.authorizationStatus == .restricted
        return VStack(spacing: 14) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.white.opacity(0.4))

            Text(isDenied ? L("需要相簿存取權限") : L("直接瀏覽 iPhone 相簿"))
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))

            Text(isDenied
                 ? L("請前往 iPhone「設定」開啟 RawDirect 的照片權限，即可在主頁直接修圖。")
                 : L("授權後主頁會自動顯示你的照片與 ProRAW，點擊即可直接調色。"))
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.5))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 36)

            Button(isDenied ? L("前往系統設定") : L("允許存取相簿")) {
                if isDenied {
                    if let settingsURL = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(settingsURL)
                    }
                } else {
                    photoLibrary.requestAccessAndLoadIfNeeded()
                }
            }
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.black)
            .padding(.horizontal, 22)
            .padding(.vertical, 10)
            .background(Color.white, in: Capsule())
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - External Camera / SD Card Culling Grid

    private struct PhotoDateSection: Identifiable {
        let id: String
        let title: String
        let sortDate: Date
        let items: [RAWPhotoItem]
    }

    private static let sameYearDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("MMMd")
        return formatter
    }()

    private static let differentYearDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("yMMMd")
        return formatter
    }()

    private var groupedExternalPhotoSections: [PhotoDateSection] {
        let calendar = Calendar.current
        let now = Date()
        let currentYear = calendar.component(.year, from: now)

        var buckets: [Date: [RAWPhotoItem]] = [:]
        var unknownItems: [RAWPhotoItem] = []

        for item in filteredExternalPhotos {
            if let date = item.creationDate {
                let dayStart = calendar.startOfDay(for: date)
                buckets[dayStart, default: []].append(item)
            } else {
                unknownItems.append(item)
            }
        }

        var sections: [PhotoDateSection] = buckets.keys.sorted(by: >).map { dayStart in
            let title: String
            if calendar.isDateInToday(dayStart) {
                title = L("今天")
            } else if calendar.isDateInYesterday(dayStart) {
                title = L("昨天")
            } else if calendar.component(.year, from: dayStart) == currentYear {
                title = Self.sameYearDateFormatter.string(from: dayStart)
            } else {
                title = Self.differentYearDateFormatter.string(from: dayStart)
            }

            let sortedItems = (buckets[dayStart] ?? []).sorted {
                ($0.creationDate ?? .distantPast) > ($1.creationDate ?? .distantPast)
            }
            return PhotoDateSection(
                id: "day-\(Int(dayStart.timeIntervalSince1970))",
                title: title,
                sortDate: dayStart,
                items: sortedItems
            )
        }

        if !unknownItems.isEmpty {
            sections.append(
                PhotoDateSection(
                    id: "unknown-date",
                    title: L("未知日期"),
                    sortDate: .distantPast,
                    items: unknownItems
                )
            )
        }

        return sections
    }

    private var externalScanningStatusText: String {
        if cameraManager.isViewingCamera && cameraManager.isCatalogLoading {
            if cameraManager.catalogProgress > 0 {
                return LF("正在讀取相機相片… %d%%", cameraManager.catalogProgress)
            }
            if cameraManager.hasOpenedSession {
                if cameraManager.loadingElapsedSeconds >= 5 {
                    return LF("相機已連線，正在建立照片索引… (%ds)", cameraManager.loadingElapsedSeconds)
                }
                return L("相機已連線，正在建立照片索引…")
            }
            return L("正在與相機建立連線…")
        }
        return L("正在讀取記憶卡相片…")
    }

    private var externalPhotoGridView: some View {
        VStack(spacing: 0) {
            filterBarView(items: externalPhotos, selection: $externalFilter)

            if filteredExternalPhotos.isEmpty {
                if isStreamingExternalPhotos {
                    VStack(spacing: 12) {
                        ProgressView()
                            .tint(.white.opacity(0.75))
                        Text(externalScanningStatusText)
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.65))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 28)

                        if cameraManager.isViewingCamera && cameraManager.loadingElapsedSeconds >= 8 {
                            Text(L("大容量記憶卡首次索引較慢，請保持相機開機"))
                                .font(.system(size: 12))
                                .foregroundStyle(.white.opacity(0.42))
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 36)

                            Button(L("重新連線")) {
                                cameraManager.retryCameraConnection()
                            }
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.85))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 7)
                            .background(Color.white.opacity(0.12), in: Capsule())
                            .padding(.top, 4)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if isUsingCamera && externalPhotos.isEmpty {
                    VStack(spacing: 14) {
                        Image(systemName: "camera")
                            .font(.system(size: 32, weight: .light))
                            .foregroundStyle(.white.opacity(0.35))
                        Text("尚未讀到相機內的照片")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.85))
                        Text("請確認相機開機未休眠、USB 模式為「USB 讀卡機」，或點下方重試。")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.white.opacity(0.45))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 36)
                        Button("重新讀取") {
                            cameraManager.retryCameraConnection()
                        }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 9)
                        .background(Color.white, in: Capsule())
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ContentUnavailableView(
                        LF("沒有符合「%@」的照片", externalFilter.localizedTitle),
                        systemImage: externalFilter.symbol,
                        description: Text("切換上方分類標籤以檢視其他檔案。")
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(groupedExternalPhotoSections) { section in
                            let sectionURLs = Set(section.items.map(\.url))
                            let allSectionSelected = !sectionURLs.isEmpty && sectionURLs.isSubset(of: selectedForDeletion)

                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 8) {
                                    Text(section.title)
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(.white.opacity(0.9))

                                    Text(LF("%d 張", section.items.count))
                                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                                        .foregroundStyle(.white.opacity(0.42))

                                    Spacer()

                                    if isSelectionMode {
                                        Button {
                                            UISelectionFeedbackGenerator().selectionChanged()
                                            if allSectionSelected {
                                                selectedForDeletion.subtract(sectionURLs)
                                            } else {
                                                selectedForDeletion.formUnion(sectionURLs)
                                            }
                                        } label: {
                                            Text(allSectionSelected ? L("取消本日") : L("全選本日"))
                                                .font(.system(size: 12, weight: .semibold))
                                                .foregroundStyle(allSectionSelected ? .black : .white.opacity(0.88))
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 4)
                                                .background(
                                                    allSectionSelected ? Color.white : Color.white.opacity(0.14),
                                                    in: Capsule()
                                                )
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.horizontal, 14)
                                .padding(.top, 4)

                                LazyVGrid(columns: columns, spacing: 1.5) {
                                    ForEach(section.items) { item in
                                        let isSelected = selectedForDeletion.contains(item.url)
                                        if isSelectionMode {
                                            Button {
                                                UISelectionFeedbackGenerator().selectionChanged()
                                                if isSelected {
                                                    selectedForDeletion.remove(item.url)
                                                } else {
                                                    selectedForDeletion.insert(item.url)
                                                }
                                            } label: {
                                                RAWThumbnailCell(
                                                    item: item,
                                                    isSelectionMode: true,
                                                    isSelected: isSelected
                                                )
                                            }
                                            .buttonStyle(.plain)
                                        } else {
                                            NavigationLink(value: item) {
                                                RAWThumbnailCell(
                                                    item: item,
                                                    isSelectionMode: false,
                                                    isSelected: false
                                                )
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .padding(.top, 6)
                    .padding(.bottom, 16)
                }
            }
        }
        .overlay(alignment: .bottom) {
            if let toast = batchExportToast {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color(red: 0.30, green: 0.86, blue: 0.48))
                    Text(toast)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(
                    Capsule().stroke(Color.white.opacity(0.15), lineWidth: 0.6)
                )
                .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
                .padding(.bottom, isSelectionMode ? 72 : 24)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .safeAreaInset(edge: .bottom) {
            if isSelectionMode {
                HStack(spacing: 10) {
                    if isExportingBatch {
                        HStack(spacing: 8) {
                            ProgressView()
                                .tint(.white)
                                .scaleEffect(0.85)
                            Text(LF("正在匯出 %d / %d…", batchExportCompleted, batchExportTotal))
                                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.9))
                        }
                    } else {
                        Text(selectedForDeletion.isEmpty
                             ? L("點選要處理的照片")
                             : LF("已選取 %d 張", selectedForDeletion.count))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.white.opacity(0.8))
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    Button {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        isShowingBatchExportConfirm = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "square.and.arrow.down")
                                .font(.system(size: 13, weight: .semibold))
                            Text(L("匯出相簿"))
                                .font(.system(size: 13, weight: .semibold))
                        }
                        .foregroundStyle(selectedForDeletion.isEmpty ? .white.opacity(0.45) : .white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(
                            selectedForDeletion.isEmpty
                                ? Color.white.opacity(0.14)
                                : Color(red: 0.04, green: 0.52, blue: 1.0),
                            in: Capsule()
                        )
                    }
                    .disabled(selectedForDeletion.isEmpty || isDeletingBatch || isExportingBatch)

                    Button {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        isShowingBatchDeleteConfirm = true
                    } label: {
                        HStack(spacing: 5) {
                            if isDeletingBatch {
                                ProgressView()
                                    .tint(.white)
                                    .scaleEffect(0.8)
                            } else {
                                Image(systemName: "trash")
                                    .font(.system(size: 13, weight: .semibold))
                            }
                            Text("刪除")
                                .font(.system(size: 13, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 9)
                        .background(
                            selectedForDeletion.isEmpty
                                ? Color.red.opacity(0.22)
                                : Color(red: 0.88, green: 0.22, blue: 0.22),
                            in: Capsule()
                        )
                    }
                    .disabled(selectedForDeletion.isEmpty || isDeletingBatch || isExportingBatch)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial)
                .overlay(alignment: .top) {
                    Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.5)
                }
            }
        }
    }

    // MARK: - Shared RAW / JPEG Filter Bar

    private func filterBarView(
        items: [RAWPhotoItem],
        showCounts: Bool = true,
        selection: Binding<GalleryFilter>
    ) -> some View {
        let rawCount = items.filter(\.isRAW).count
        let jpegCount = items.count - rawCount

        return HStack(spacing: 8) {
            ForEach(GalleryFilter.allCases) { filter in
                let isSelected = selection.wrappedValue == filter
                let count: Int = {
                    switch filter {
                    case .all: return items.count
                    case .rawOnly: return rawCount
                    case .jpegOnly: return jpegCount
                    }
                }()

                Button {
                    UISelectionFeedbackGenerator().selectionChanged()
                    withAnimation(.easeInOut(duration: 0.16)) {
                        selection.wrappedValue = filter
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: filter.symbol)
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(filter.localizedTitle)
                            .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                        if showCounts {
                            Text("\(count)")
                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                .foregroundStyle(isSelected ? Color.black.opacity(0.65) : Color.white.opacity(0.45))
                        }
                    }
                    .foregroundStyle(isSelected ? .black : .white.opacity(0.75))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(
                        isSelected ? Color.white : Color.white.opacity(0.07),
                        in: Capsule()
                    )
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Color.black.opacity(0.32))
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.white.opacity(0.06)).frame(height: 0.5)
        }
    }

    // MARK: - Actions

    private func exitSelectionMode() {
        batchExportTask?.cancel()
        batchExportTask = nil
        isExportingBatch = false
        isSelectionMode = false
        selectedForDeletion.removeAll()
    }

    private func startBatchExport() {
        let itemsToExport = filteredExternalPhotos.filter { selectedForDeletion.contains($0.url) }
        guard !itemsToExport.isEmpty else { return }

        if !storeManager.isPro && itemsToExport.contains(where: \.isRAW) && !storeManager.canExport {
            isShowingPaywall = true
            return
        }

        batchExportTask?.cancel()
        isExportingBatch = true
        batchExportCompleted = 0
        batchExportTotal = itemsToExport.count

        batchExportTask = Task {
            var successCount = 0
            var hitPaywall = false
            var lastError: Error?

            for item in itemsToExport {
                if Task.isCancelled { break }
                if item.isRAW && !storeManager.isPro && !storeManager.canExport {
                    hitPaywall = true
                    break
                }
                do {
                    try await RAWProcessingEngine.shared.exportBatchItemToPhotoLibrary(
                        url: item.url,
                        isRAW: item.isRAW
                    )
                    if item.isRAW {
                        storeManager.recordSuccessfulExport()
                    }
                    successCount += 1
                    batchExportCompleted = successCount
                } catch {
                    lastError = error
                }
            }

            isExportingBatch = false
            batchExportTask = nil

            if successCount > 0 {
                PhotoLibraryManager.shared.reloadPhotos()
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                showBatchToast(LF("已匯出 %d 張至相簿", successCount))
                if !hitPaywall {
                    exitSelectionMode()
                }
            } else if let lastError {
                cameraManager.errorMessage = lastError.localizedDescription
            }

            if hitPaywall {
                isShowingPaywall = true
            }
        }
    }

    private func showBatchToast(_ message: String) {
        withAnimation(.easeOut(duration: 0.2)) {
            batchExportToast = message
        }
        Task {
            try? await Task.sleep(for: .seconds(2.6))
            withAnimation(.easeIn(duration: 0.25)) {
                if batchExportToast == message {
                    batchExportToast = nil
                }
            }
        }
    }

    private func deleteItems(_ items: [RAWPhotoItem]) async -> Bool {
        if let first = items.first, PhotoLibraryManager.isPhotoLibraryURL(first.url) {
            return await photoLibrary.deletePhotos(items)
        } else if isUsingCamera {
            let result = await cameraManager.deletePhotos(items)
            return !result.deletedURLs.isEmpty
        } else if isUsingExternalStorage {
            let result = await storageManager.deletePhotos(items)
            return !result.deletedURLs.isEmpty
        }
        return false
    }

    private func presentLimitedPhotoPicker() {
        guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
              let rootVC = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController else {
            return
        }
        PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: rootVC)
    }
}

private struct ScalePressButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.985 : 1.0)
            .opacity(configuration.isPressed ? 0.92 : 1.0)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

private struct RAWThumbnailCell: View {
    let item: RAWPhotoItem
    let isSelectionMode: Bool
    let isSelected: Bool
    @State private var thumbnail: UIImage?
    @State private var loadFinished = false

    var body: some View {
        Color(white: 0.09)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let thumbnail {
                    Image(uiImage: thumbnail)
                        .resizable()
                        .scaledToFill()
                } else if loadFinished {
                    Image(systemName: "photo")
                        .font(.system(size: 20))
                        .foregroundStyle(.white.opacity(0.25))
                } else {
                    ProgressView()
                        .tint(.white.opacity(0.35))
                        .scaleEffect(0.75)
                }
            }
            .overlay(alignment: .bottomLeading) {
                Text(item.fileExtension)
                    .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(item.isRAW ? .white : .white.opacity(0.7))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(
                        item.isRAW ? Color.black.opacity(0.72) : Color.black.opacity(0.45),
                        in: RoundedRectangle(cornerRadius: 3)
                    )
                    .padding(5)
            }
            .overlay(alignment: .topTrailing) {
                if isSelectionMode {
                    ZStack {
                        Circle()
                            .fill(isSelected ? Color(red: 0.04, green: 0.52, blue: 1.0) : Color.black.opacity(0.55))
                            .frame(width: 24, height: 24)
                            .overlay(
                                Circle()
                                    .stroke(Color.white.opacity(isSelected ? 1.0 : 0.7), lineWidth: 1.5)
                            )
                        if isSelected {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.white)
                        }
                    }
                    .padding(6)
                }
            }
            .clipped()
            .contentShape(Rectangle())
            .task(id: item.url) {
                if let cached = ThumbnailLoader.shared.cachedThumbnail(for: item.url) {
                    thumbnail = cached
                    loadFinished = true
                    return
                }
                thumbnail = await ThumbnailLoader.shared.thumbnail(for: item.url, maxPixelSize: 400)
                loadFinished = true
            }
    }
}


private struct RecentExportPreviewView: View {
    let entry: RecentExportItem
    let image: UIImage?

    @Environment(\.dismiss) private var dismiss
    @State private var fullResImage: UIImage?
    @State private var scale: CGFloat = 1.0
    @State private var lastScale: CGFloat = 1.0

    private var displayedImage: UIImage? {
        fullResImage ?? image
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let displayedImage {
                Image(uiImage: displayedImage)
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(scale)
                    .gesture(
                        MagnificationGesture()
                            .onChanged { val in
                                scale = max(1.0, min(5.0, lastScale * val))
                            }
                            .onEnded { _ in
                                lastScale = scale
                            }
                    )
                    .onTapGesture(count: 2) {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                            if scale > 1.05 {
                                scale = 1.0
                                lastScale = 1.0
                            } else {
                                scale = 2.5
                                lastScale = 2.5
                            }
                        }
                    }
            }

            VStack {
                HStack {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(.ultraThinMaterial, in: Circle())
                    }

                    Spacer()

                    VStack(spacing: 2) {
                        Text(entry.originalFileName)
                            .font(.system(size: 13, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(entry.exportedAt.formatted(date: .abbreviated, time: .shortened))
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.55))
                    }

                    Spacer()

                    if let displayedImage {
                        ShareLink(
                            item: Image(uiImage: displayedImage),
                            preview: SharePreview(entry.originalFileName, image: Image(uiImage: displayedImage))
                        ) {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 36, height: 36)
                                .background(.ultraThinMaterial, in: Circle())
                        }
                    } else {
                        Color.clear.frame(width: 36, height: 36)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)

                Spacer()
            }
        }
        .task(id: entry.id) {
            fullResImage = await RecentExportsStore.shared.loadFullResolutionImage(for: entry)
        }
    }
}
