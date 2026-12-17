import AVKit
import PhotosUI
import UniformTypeIdentifiers
import SwiftUI
import UIKit

private enum VaultSortOrder: String, CaseIterable, Identifiable {
    case importedNewest = "最近导入"
    case capturedNewest = "最近拍摄"
    var id: Self { self }
}

struct VaultView: View {
    @EnvironmentObject private var store: VaultStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.verticalSizeClass) private var vertical
    @FocusState private var searching: Bool
    @State private var showSource = false
    @State private var showFiles = false
    @State private var showMove = false
    @State private var nextSource: ImportSource?
    @State private var batch: VaultImportBatch?
    private enum ImportSource { case photos, files, camera, album }
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var showPhotoPicker = false
    @State private var selectedAlbum: String?
    @State private var path: [VaultItem] = []
    @State private var showAlbums = false
    @State private var showNewAlbum = false
    @State private var mediaFilter: VaultMediaKind?
    @State private var favoritesOnly = false
    @State private var showCamera = false
    @State private var showTrash = false
    @State private var showManagement = false
    @State private var albumTargets: Set<UUID> = []
    @State private var newAlbumName = ""
    @State private var sortOrder: VaultSortOrder = .importedNewest
    @State private var isSelecting = false
    @State private var selectedIDs: Set<UUID> = []
    @State private var confirmBatchDelete = false
    @State private var searchText = ""
    @State private var dateScope: VaultDateScope = .all
    @State private var selectedDay: Date?
    @State private var dateInput = Date()
    @State private var showDatePicker = false
    @State private var showOriginals = false
    @State private var confirmBatchExport = false
    @State private var batchShare: VaultExport?
    @State private var preparingExport = false
    @State private var exportTask: Task<Void, Never>?
    let onLock: () -> Void

    private var albumItems: [VaultItem] {
        let all = store.activeItems
        guard let selectedAlbum else { return all }
        return all.filter { $0.albumName == selectedAlbum }
    }

    private var columns: [GridItem] {
        let n = dynamicTypeSize.isAccessibilitySize ? 2 : (vertical == .compact ? 5 : 3)
        return Array(repeating: GridItem(.flexible(), spacing: 3), count: n)
    }

    private var visibleItems: [VaultItem] {
        let filtered = albumItems.filter { item in
            (!favoritesOnly || item.isFavorite)
                && (mediaFilter == nil || item.mediaKind == mediaFilter)
                && item.matches(query: searchText, dateScope: dateScope, day: selectedDay)
        }
        return filtered.sorted { lhs, rhs in
            switch sortOrder {
            case .importedNewest:
                lhs.importedAt > rhs.importedAt
            case .capturedNewest:
                (lhs.capturedAt ?? lhs.importedAt) > (rhs.capturedAt ?? rhs.importedAt)
            }
        }
    }

    var body: some View {
        presentedNavigation
            .onChange(of: store.albums) { names in
                guard store.isLoaded else { return }
                if let selectedAlbum, !names.contains(selectedAlbum) {
                    self.selectedAlbum = nil
                    finishSelection()
                }
            }
            .onChange(of: searchText) { _ in finishSelection() }
            .onChange(of: dateScope) { _ in finishSelection() }
            .onChange(of: selectedDay) { _ in finishSelection() }
            .alert("新建相册", isPresented: $showNewAlbum) {
                TextField("相册名称", text: $newAlbumName)
                    .accessibilityIdentifier("album-name")
                Button("取消", role: .cancel) {
                    albumTargets = []
                    newAlbumName = ""
                }
                Button("创建") {
                    tryAction {
                        selectedAlbum = try store.createAlbum(newAlbumName, moving: albumTargets)
                        favoritesOnly = false
                        mediaFilter = nil
                        albumTargets = []
                        newAlbumName = ""
                        finishSelection()
                    }
                }
                .disabled(newAlbumName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .alert("操作失败", isPresented: errorAlertBinding) {
                Button("好", role: .cancel) { store.errorMessage = nil }
            } message: {
                Text(store.errorMessage ?? "未知错误")
            }
            .confirmationDialog("移到最近删除？", isPresented: $confirmBatchDelete, titleVisibility: .visible) {
                Button("移动 \(selectedIDs.count) 个项目", role: .destructive) {
                    tryAction { try store.moveToTrash(selectedIDs) }
                    finishSelection()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("这些项目将在 30 天后自动永久删除。")
            }
            .confirmationDialog("导出会产生新的可见副本", isPresented: $confirmBatchExport, titleVisibility: .visible) {
                Button("导出 \(selectedIDs.count) 个项目") { prepareBatchExport() }
                Button("取消", role: .cancel) {}
            } message: { Text("文件或其他 App 中会留下副本，请选择可信的保存位置。") }
    }

    private var presentedNavigation: some View {
        navigationView
            .sheet(isPresented: $showAlbums) {
                VaultAlbumsView(onLock: onLock) { album in
                    selectedAlbum = album
                    clearFilters()
                }
            }
            .sheet(isPresented: $showCamera) {
                CameraPicker { image in
                    tryAction { try store.importCapturedImage(image, toAlbum: selectedAlbum) }
                }
                .ignoresSafeArea()
            }
            .sheet(isPresented: $showTrash) {
                RecentlyDeletedView(onLock: onLock)
            }
            .sheet(isPresented: $showManagement) {
                VaultManagementView(onLock: onLock)
            }
            .sheet(item: $batch) { selection in
                VaultImportFlow(batch: selection, album: $selectedAlbum, onLock: onLock)
            }
            .sheet(isPresented: $showSource, onDismiss: presentSource) {
                sourceSheet.presentationDetents([.medium, .large])
            }
            .sheet(isPresented: $showMove) {
                moveSheet.presentationDetents([.large])
            }
            .fileImporter(isPresented: $showFiles, allowedContentTypes: [.image, .movie], allowsMultipleSelection: true) { selection in
                guard store.isLoaded else { return }
                do {
                    let files = try selection.get()
                    guard !files.isEmpty else { return }
                    clearFilters()
                    batch = VaultImportBatch(files: files)
                } catch { store.errorMessage = error.localizedDescription }
            }
            .sheet(isPresented: $showOriginals) { VaultOriginalsView(onLock: onLock) }
            .modifier(VaultSharePresenter(files: $batchShare))
            .sheet(isPresented: $showDatePicker) {
                NavigationStack {
                    ScrollView {
                        DatePicker("定位日期", selection: $dateInput, displayedComponents: .date)
                            .datePickerStyle(.graphical).padding()
                    }
                        .navigationTitle("按日期查找")
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("取消") { showDatePicker = false } }
                            ToolbarItem(placement: .confirmationAction) {
                                Button("查看当天") { selectedDay = dateInput; dateScope = .all; showDatePicker = false }
                            }
                        }
                        .safeAreaInset(edge: .bottom) { VaultLockBar(onLock: onLock) }
                }
                .presentationDetents([.large])
            }
    }

    private func presentSource() {
        guard let action = nextSource, store.isLoaded else { return }
        nextSource = nil
        switch action {
        case .photos: requestPhotoImport()
        case .files: showFiles = true
        case .camera: showCamera = true
        case .album: albumTargets = []; showNewAlbum = true
        }
    }

    private func sourceRow(_ source: ImportSource, _ title: String, _ detail: String, _ icon: String) -> some View {
        Button {
            nextSource = source
            showSource = false
        } label: {
            HStack(spacing: 13) {
                Image(systemName: icon).font(.title2).foregroundStyle(Sky.blue)
                    .frame(width: 47, height: 47).background(Sky.blue.opacity(0.09), in: RoundedRectangle(cornerRadius: 14))
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline)
                    Text(detail).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.secondary).font(.caption)
            }.padding(.vertical, 5).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private var sourceSheet: some View {
        NavigationStack {
            List {
                sourceRow(.photos, "从照片选择", "选择照片和视频", "photo")
                    .accessibilityIdentifier("source-photos")
                sourceRow(.camera, "拍摄", "直接保存到私人空间", "camera")
                    .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))
                sourceRow(.files, "从文件选择", "保留来源文件", "doc")
                sourceRow(.album, "新建相册", "为照片和视频分组", "folder.badge.plus")
            }
            .listStyle(.plain)
            .navigationTitle("添加项目").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { showSource = false } } }
            .safeAreaInset(edge: .bottom) { VaultLockBar(onLock: onLock) }
        }
    }

    private var moveSheet: some View {
        NavigationStack {
            List {
                Section("目标相册") {
                    ForEach(store.albums, id: \.self) { album in
                        Button { moveSelected(to: album) } label: {
                            HStack(spacing: 14) {
                                AlbumArt(items: store.activeItems.filter { $0.albumName == album })
                                    .frame(width: 52, height: 52)
                                Text(album)
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption)
                            }
                        }
                    }
                }
                Button {
                    albumTargets = selectedIDs
                    showMove = false
                    showNewAlbum = true
                } label: { Label("新建相册", systemImage: "plus.circle") }
                Button("移出当前相册") { moveSelected(to: nil) }
            }
            .navigationTitle("移动 \(selectedIDs.count) 个项目").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { showMove = false } } }
            .safeAreaInset(edge: .bottom) { VaultLockBar(onLock: onLock) }
        }
    }

    private func moveSelected(to album: String?) {
        showMove = false
        tryAction { try store.assign(selectedIDs, toAlbum: album) }
        finishSelection()
    }

    private var navigationView: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                if !isSelecting && vertical != .compact {
                    VaultCounts(items: albumItems)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 21).padding(.bottom, 10)
                }
                if !isSelecting {
                    searchBar
                    filterBar
                    if hasFilters { filterSummary }
                }
                vaultContent
                    .contentShape(Rectangle())
                    .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { value in
                        guard path.isEmpty, !store.isBusy, !preparingExport,
                              VaultGridSelection.canExit(startX: value.startLocation.x,
                                                         translation: value.translation,
                                                         selecting: isSelecting) else { return }
                        onLock()
                    })
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .accessibilityAction(.escape) {
                if isSelecting { finishSelection() } else { onLock() }
            }
            .navigationTitle(selectedAlbum ?? "私人空间")
            .navigationBarTitleDisplayMode(.large)
            .navigationDestination(for: VaultItem.self) { item in
                VaultDetailView(itemID: item.id, galleryIDs: visibleItems.map(\.id), onLock: onLock)
            }
            .toolbar { vaultToolbar }

            .overlay {
                if store.isBusy || preparingExport {
                    ZStack {
                        Color.black.opacity(0.18).ignoresSafeArea()
                        VStack(spacing: 16) {
                            ProgressView(preparingExport ? "正在准备导出…" : "正在安全导入…")
                            if let progress = store.importProgress {
                                Text("已处理 \(progress.completed) / \(progress.total) 项").font(.subheadline.monospacedDigit())
                                Text(progress.currentName).font(.caption).lineLimit(2)
                            }
                            Button(store.importProgress?.cancelling == true ? "正在取消…" : "取消") {
                                store.cancelImport(); exportTask?.cancel()
                            }
                            .disabled(store.importProgress?.cancelling == true)
                            Button("锁定退出", action: onLock)
                        }
                            .padding(20)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                }
            }
            .onChange(of: pickerItems) { newItems in
                guard !newItems.isEmpty, store.isLoaded else { return }
                pickerItems = []
                clearFilters()
                batch = VaultImportBatch(photos: newItems)
            }
            .photosPicker(
                isPresented: $showPhotoPicker,
                selection: $pickerItems,
                maxSelectionCount: 50,
                matching: .any(of: [.images, .videos]),
                preferredItemEncoding: .current,
                photoLibrary: .shared()
            )
            .onDisappear { exportTask?.cancel() }
        }
        .safeAreaInset(edge: .bottom) {
            if path.isEmpty {
                if isSelecting { selectionBar } else { quickBar }
            }
        }
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索名称、备注或日期", text: $searchText)
                    .focused($searching)
                    .submitLabel(.search).onSubmit { searching = false }
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("vault-search")
                if !searchText.isEmpty {
                    Button { searchText = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .accessibilityLabel("清空搜索")
                }
            }
            .font(.subheadline).padding(.horizontal, 12).frame(minHeight: 42)
            .background(Sky.soft, in: RoundedRectangle(cornerRadius: 14))
            if searching {
                Button("取消") { searching = false; searchText = "" }
            } else {
                Menu {
                    Picker("排序", selection: $sortOrder) {
                        ForEach(VaultSortOrder.allCases) { order in Text(order.rawValue).tag(order) }
                    }
                    dateMenuItems
                } label: { SkySymbol(icon: "slider.horizontal.3") }
                .accessibilityLabel("排序和筛选")
            }
        }.padding(.horizontal, 19).padding(.bottom, 6)
    }

    @ViewBuilder private var dateMenuItems: some View {
        ForEach(VaultDateScope.allCases) { scope in
            Button(scope.rawValue) { selectedDay = nil; dateScope = scope }
        }
        Button("选择日期…") { showDatePicker = true }
    }

    private func tab(_ text: String, active: Bool, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            VStack(spacing: 10) {
                Text(text).font(.body.weight(active ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.65)
                    .foregroundStyle(active ? Sky.blue : Color.secondary)
                Capsule().fill(active ? Sky.blue : .clear).frame(width: 25, height: 3)
            }.frame(maxWidth: .infinity, minHeight: 41, alignment: .bottom).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
    }

    private var filterBar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                tab("全部", active: mediaFilter == nil && !favoritesOnly && selectedAlbum == nil) { selectedAlbum = nil; clearFilters() }
                tab("照片", active: mediaFilter == .photo) { favoritesOnly = false; mediaFilter = .photo }
                tab("视频", active: mediaFilter == .video) { favoritesOnly = false; mediaFilter = .video }
                tab("收藏", active: favoritesOnly) { mediaFilter = nil; favoritesOnly = true }
                tab("相册", active: selectedAlbum != nil && mediaFilter == nil && !favoritesOnly) { searching = false; showAlbums = true }
                    .accessibilityIdentifier("vault-albums")
            }.padding(.horizontal, 5).padding(.bottom, 2)
            Divider()
        }
    }

    private struct DayGroup: Identifiable {
        let id: Date
        let items: [VaultItem]
    }

    private func grouped(_ items: [VaultItem]) -> [DayGroup] {
        let calendar = Calendar.current
        let days = Dictionary(grouping: items) { item in
            calendar.startOfDay(for: sortOrder == .capturedNewest ? (item.capturedAt ?? item.importedAt) : item.importedAt)
        }
        return days.keys.sorted(by: >).map { DayGroup(id: $0, items: days[$0] ?? []) }
    }

    private func dayHeader(_ day: DayGroup) -> some View {
        HStack {
            Text(day.id.formatted(.dateTime.year().month().day())).font(.headline)
            Spacer()
            let ids = Set(day.items.map(\.id))
            Button {
                guard isSelecting else { beginSelection(); return }
                if ids.isSubset(of: selectedIDs) { selectedIDs.subtract(ids) }
                else { selectedIDs.formUnion(ids) }
            } label: {
                HStack(spacing: 5) {
                    Text(isSelecting ? (ids.isSubset(of: selectedIDs) ? "取消当天" : "全选当天") : "选择")
                    Image(systemName: "checkmark.circle")
                }.font(.subheadline)
            }
            .accessibilityIdentifier("vault-select-day")
        }.padding(.horizontal, 19).frame(minHeight: 48)
    }

    private var vaultContent: some View {
        let items = visibleItems
        return ScrollView {
            if items.isEmpty {
                VStack(spacing: 16) {
                    Image(systemName: hasFilters ? "magnifyingglass" : "folder.fill")
                        .font(.system(size: 80, weight: .light))
                        .foregroundStyle(LinearGradient(colors: [.cyan, Sky.blue], startPoint: .top, endPoint: .bottom))
                        .shadow(color: Sky.blue.opacity(0.22), radius: 16, y: 10)
                        .overlay { if !hasFilters { Image(systemName: "lock.fill").font(.title2).foregroundStyle(.white) } }
                    Text(emptyTitle).font(.title2.bold()).multilineTextAlignment(.center)
                    Text(emptyDescription).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button {
                        if hasFilters { clearFilters() }
                        else { showSource = true }
                    } label: {
                        Label(hasFilters ? "清除筛选" : "添加照片或视频", systemImage: hasFilters ? "xmark" : "plus")
                    }.buttonStyle(SkyAction()).padding(.top, 10)
                }.frame(maxWidth: 470).padding(24).padding(.top, 20).frame(maxWidth: .infinity)
            } else {
                LazyVStack(spacing: 0) {
                    if let album = selectedAlbum, !hasFilters && !isSelecting {
                        albumHeader(album)
                    }
                    ForEach(grouped(items)) { day in
                        dayHeader(day)
                        if mediaFilter == .video {
                            gridItem(day.items[0], ratio: 2.1)
                                .padding(.horizontal, 12).padding(.bottom, 6)
                            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible())], spacing: 6) {
                                ForEach(day.items.dropFirst()) { item in gridItem(item, ratio: 1.55) }
                            }.padding(.horizontal, 12)
                        } else {
                            LazyVGrid(columns: columns, spacing: 3) {
                                ForEach(day.items) { item in gridItem(item) }
                            }.padding(.horizontal, 5)
                        }
                    }
                }
                .padding(.bottom, 8)
                .overlayPreferenceValue(VaultGridFrames.self) { frames in
                    if isSelecting {
                        VaultSelectionPan(frames: frames, order: items.map(\.id), selected: $selectedIDs)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .allowsHitTesting(false)
                    }
                }
                .coordinateSpace(name: "vault-selection-grid")
            }
        }.scrollDismissesKeyboard(.interactively)
    }

    private func albumHeader(_ name: String) -> some View {
        let content = albumItems
        return ZStack(alignment: .bottomLeading) {
            AlbumArt(items: content, ratio: 2.2)
            LinearGradient(colors: [.clear, .black.opacity(0.62)], startPoint: .top, endPoint: .bottom)
            HStack {
                Text(name).font(.title2.bold()).lineLimit(1)
                Spacer()
                Button(action: requestPhotoImport) { Image(systemName: "plus").font(.title3)
                    .frame(width: 40, height: 40).background(.white.opacity(0.28), in: Circle()) }
                    .accessibilityLabel("导入到当前相册")
            }.foregroundStyle(.white).padding(16)
        }.clipShape(RoundedRectangle(cornerRadius: 19)).padding(.horizontal, 17).padding(.top, 14)
    }

    @ViewBuilder
    private func gridItem(_ item: VaultItem, ratio: CGFloat = 1) -> some View {
        if isSelecting {
            Button {
                if selectedIDs.contains(item.id) {
                    selectedIDs.remove(item.id)
                } else {
                    selectedIDs.insert(item.id)
                }
            } label: {
                VaultGridCell(item: item, isSelected: selectedIDs.contains(item.id), ratio: ratio, selecting: true)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("vault-select-cell")
            .background {
                GeometryReader { geo in
                    Color.clear.preference(key: VaultGridFrames.self,
                        value: [item.id: geo.frame(in: .named("vault-selection-grid"))])
                }
            }
        } else {
            NavigationLink(value: item) {
                VaultGridCell(item: item, ratio: ratio)
            }
            .accessibilityIdentifier("vault-media-link")
            .buttonStyle(.plain)
            .contextMenu { itemContextMenu(item) }
        }
    }

    @ViewBuilder
    private func itemContextMenu(_ item: VaultItem) -> some View {
        Button {
            tryAction { try store.toggleFavorite(item) }
        } label: {
            Label(item.isFavorite ? "取消收藏" : "收藏", systemImage: item.isFavorite ? "heart.slash" : "heart")
        }
        if item.albumName != nil {
            Button { tryAction { try store.setCover(item) } } label: { Label("设为相册封面", systemImage: "photo") }
        }
        albumMenu(for: item)
        Button(role: .destructive) {
            tryAction { try store.moveToTrash(item) }
        } label: {
            Label("移到最近删除", systemImage: "trash")
        }
    }

    @ToolbarContentBuilder
    private var vaultToolbar: some ToolbarContent {
        ToolbarItem(placement: .navigationBarLeading) {
            if isSelecting {
                Button("取消") { finishSelection() }
            } else if selectedAlbum != nil {
                Button("相册") { showAlbums = true }
            }
        }
        ToolbarItemGroup(placement: .navigationBarTrailing) {
            if isSelecting {
                Button(selectedIDs.count == visibleItems.count ? "取消全选" : "全选") {
                    selectedIDs = selectedIDs.count == visibleItems.count ? [] : Set(visibleItems.map(\.id))
                }
            } else {
                vaultMenu
                Button { searching = false; showSource = true } label: { SkySymbol(icon: "plus", prominent: true) }
                    .accessibilityIdentifier("vault-import").accessibilityLabel("添加项目")
                    .disabled(store.isBusy)
            }
        }
    }

    private var vaultMenu: some View {
        Menu {
            Button {
                albumTargets = []
                showNewAlbum = true
            } label: {
                Label("新建相册", systemImage: "folder.badge.plus")
            }
            Button {
                showCamera = true
            } label: {
                Label("拍照", systemImage: "camera")
            }
            .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))

            Divider()
            Menu("排序") {
                ForEach(VaultSortOrder.allCases) { order in
                    Button {
                        sortOrder = order
                    } label: {
                        if sortOrder == order {
                            Label(order.rawValue, systemImage: "checkmark")
                        } else {
                            Text(order.rawValue)
                        }
                    }
                }
            }

            Divider()
            Button(action: beginSelection) {
                Label("选择项目", systemImage: "checkmark.circle")
            }
            .disabled(visibleItems.isEmpty)
            Button {
                showTrash = true
            } label: {
                Label("最近删除", systemImage: "trash")
            }
            Button { showOriginals = true } label: {
                Label("系统原件（\(store.pendingOriginalItems.count) 项待确认）", systemImage: "photo.badge.checkmark")
            }
            .accessibilityIdentifier("vault-originals")
            Button {
                showManagement = true
            } label: {
                Label("管理私人空间", systemImage: "gearshape")
            }
        } label: {
            Label("更多", systemImage: "ellipsis")
                .labelStyle(.iconOnly)
                .font(.body.bold()).foregroundStyle(Color.primary)
                .frame(width: 38, height: 38).background(Sky.soft, in: Circle())
                .contentShape(Rectangle())
        }
        .accessibilityIdentifier("vault-more")
    }

    private var errorAlertBinding: Binding<Bool> {
        Binding(
            get: { store.errorMessage != nil },
            set: { if !$0 { store.errorMessage = nil } }
        )
    }

    @ViewBuilder
    private func albumMenu(for item: VaultItem) -> some View {
        Menu {
            Button("不属于任何相册") {
                tryAction { try store.assign(item, toAlbum: nil) }
            }
            ForEach(store.albums, id: \.self) { album in
                Button(album) {
                    tryAction { try store.assign(item, toAlbum: album) }
                }
            }
            Button("新建相册…") {
                albumTargets = [item.id]
                showNewAlbum = true
            }
        } label: {
            Label("移动到相册", systemImage: "folder")
        }
    }

    private var emptyTitle: String {
        if hasFilters { return "没有符合条件的项目" }
        if favoritesOnly { return "还没有收藏" }
        if let selectedAlbum { return "“\(selectedAlbum)”为空" }
        return "存入第一张照片"
    }

    private var emptyDescription: String {
        if hasFilters { return "换个关键词或清除筛选试试，其他照片和视频仍保留在当前相册中。" }
        return "照片和视频会加密保存在这台 iPhone 上。卸载 App 前，请先导出要保留的内容。"
    }

    private func tryAction(_ action: () throws -> Void) {
        do { try action() } catch { store.errorMessage = error.localizedDescription }
    }

    private func requestPhotoImport() {
        pickerItems = []
        showPhotoPicker = true
    }

    private var selectionBar: some View {
        VStack(spacing: 10) {
            HStack {
                Text("已选 \(selectedIDs.count) 项").font(.footnote.monospacedDigit())
                Spacer()
                Button(action: onLock) { Label("锁定退出", systemImage: "lock") }
            }
            selectionLayout {
            Button {
                tryAction { try store.setFavorite(selectedIDs, value: true) }
                finishSelection()
            } label: {
                Label("收藏", systemImage: "heart")
            }
            .disabled(selectedIDs.isEmpty)

            Button { showMove = true } label: { Label("移动", systemImage: "folder") }
                .disabled(selectedIDs.isEmpty)

            Button { confirmBatchExport = true } label: { Label("导出", systemImage: "square.and.arrow.up") }
                .disabled(selectedIDs.isEmpty)
            Button(role: .destructive) {
                confirmBatchDelete = true
            } label: {
                Label("删除", systemImage: "trash")
            }
            .disabled(selectedIDs.isEmpty)
            }
            .font(.caption)
            .frame(maxWidth: .infinity)
        }
        .labelStyle(.titleAndIcon)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.regularMaterial)
    }

    private var selectionLayout: AnyLayout {
        if dynamicTypeSize.isAccessibilitySize {
            return AnyLayout(VStackLayout(alignment: .center, spacing: 12))
        }
        return AnyLayout(HStackLayout(alignment: .center, spacing: 16))
    }

    private var hasFilters: Bool {
        favoritesOnly || mediaFilter != nil || dateScope != .all || selectedDay != nil || !searchText.isEmpty
    }

    private func clearFilters() {
        favoritesOnly = false
        mediaFilter = nil
        dateScope = .all
        selectedDay = nil
        searchText = ""
        finishSelection()
    }

    private var filterSummary: some View {
        HStack {
            Text([favoritesOnly ? "收藏" : nil, mediaFilter == .photo ? "照片" : mediaFilter == .video ? "视频" : nil,
                  dateScope != .all ? dateScope.rawValue : nil,
                  selectedDay?.formatted(date: .numeric, time: .omitted), searchText.isEmpty ? nil : "搜索：\(searchText)"]
                .compactMap { $0 }.joined(separator: " · "))
                .font(.caption).foregroundStyle(.secondary).lineLimit(2)
            Spacer()
            Button("清除", action: clearFilters).font(.caption)
        }
        .padding(.horizontal, 16).padding(.bottom, 8)
    }

    private var quickBar: some View {
        HStack {
            Button(action: onLock) { Label("锁定退出", systemImage: "lock.fill") }
                .accessibilityIdentifier("vault-lock")
            Spacer()
            Menu { dateMenuItems } label: {
                Label("日期", systemImage: "calendar").labelStyle(.iconOnly)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }.accessibilityIdentifier("vault-calendar")
            Button("选择", action: beginSelection)
                .disabled(visibleItems.isEmpty).accessibilityIdentifier("vault-select")
        }
        .frame(minHeight: 44)
        .padding(.horizontal, 20).padding(.vertical, 6)
        .background(.regularMaterial)
    }

    private func prepareBatchExport() {
        guard !preparingExport, batchShare == nil, !selectedIDs.isEmpty else { return }
        let ids = selectedIDs
        preparingExport = true
        exportTask = Task {
            defer { preparingExport = false; exportTask = nil }
            do {
                let files = try await store.exportFiles(ids)
                guard !Task.isCancelled, store.isLoaded else { files.cleanup(); return }
                finishSelection()
                batchShare = files
            } catch is CancellationError {} catch {
                if store.isLoaded, !Task.isCancelled { store.errorMessage = error.localizedDescription }
            }
        }
    }

    private func beginSelection() {
        searching = false
        selectedIDs.removeAll()
        isSelecting = true
    }

    private func finishSelection() {
        selectedIDs = []
        isSelecting = false
    }
}

private struct VaultAlbumsView: View {
    @EnvironmentObject private var store: VaultStore
    @Environment(\.dismiss) private var dismiss
    @State private var showEditor = false
    @State private var editingAlbum: String?
    @State private var name = ""
    @State private var deletingAlbum: String?
    @State private var errorMessage: String?
    let onLock: () -> Void
    let onSelect: (String?) -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    HStack {
                        Button { onSelect(nil); dismiss() } label: { Label("全部项目", systemImage: "square.grid.2x2") }
                        Spacer()
                        Button {
                            editingAlbum = nil
                            name = ""
                            showEditor = true
                        } label: { Label("新建相册", systemImage: "plus.circle") }
                        .accessibilityIdentifier("albums-create")
                    }
                    if store.albums.isEmpty {
                        EmptyStateView("还没有相册", systemImage: "folder.badge.plus", description: "先创建相册，再添加照片或视频。")
                    }
                    let byAlbum = Dictionary(grouping: store.activeItems, by: { $0.albumName ?? "" })
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 134), spacing: 22)], spacing: 26) {
                        ForEach(store.albums, id: \.self) { album in
                            let media = byAlbum[album] ?? []
                            VStack(spacing: 12) {
                                Button { onSelect(album); dismiss() } label: {
                                    AlbumArt(items: media)
                                        .clipShape(RoundedRectangle(cornerRadius: 12))
                                        .padding(5).background(Sky.paper, in: RoundedRectangle(cornerRadius: 16))
                                        .background {
                                            RoundedRectangle(cornerRadius: 17).fill(Sky.blue.opacity(0.13))
                                                .rotationEffect(.degrees(-5)).offset(y: -3)
                                        }
                                        .shadow(color: .black.opacity(0.11), radius: 6, y: 3)
                                }
                                .buttonStyle(.plain).accessibilityIdentifier("album-\(album)")
                                .accessibilityLabel(album)
                                .contextMenu { albumActions(album) }
                                HStack(spacing: 5) {
                                    Text(album).font(.headline).lineLimit(1)
                                    Spacer(minLength: 1)
                                    Text("\(media.count)").font(.footnote).foregroundStyle(.secondary)
                                    Menu { albumActions(album) } label: {
                                        Image(systemName: "ellipsis").frame(width: 30, height: 34)
                                    }.accessibilityIdentifier("album-actions-\(album)")
                                }
                            }
                        }
                    }.padding(.top, 10)
                }.padding(22)
            }
            .navigationTitle("相册")
            .safeAreaInset(edge: .bottom) { VaultLockBar(onLock: onLock) }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
            .alert(editingAlbum == nil ? "新建相册" : "重命名相册", isPresented: $showEditor) {
                TextField("相册名称", text: $name).accessibilityIdentifier("album-name")
                Button("取消", role: .cancel) {}
                Button("保存") {
                    perform {
                        if let editingAlbum { try store.renameAlbum(editingAlbum, to: name) }
                        else { try store.createAlbum(name) }
                    }
                }
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .confirmationDialog("删除相册？", isPresented: Binding(
                get: { deletingAlbum != nil }, set: { if !$0 { deletingAlbum = nil } }
            ), titleVisibility: .visible) {
                Button("仅删除相册，保留项目", role: .destructive) {
                    if let album = deletingAlbum { perform { try store.deleteAlbum(album) } }
                    deletingAlbum = nil
                }
                Button("取消", role: .cancel) { deletingAlbum = nil }
            } message: {
                Text("照片和视频会保留在“全部项目”中，不会被删除。")
            }
            .alert("操作失败", isPresented: Binding(
                get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
            )) { Button("好", role: .cancel) { errorMessage = nil } }
            message: { Text(errorMessage ?? "") }
        }
    }

    @ViewBuilder private func albumActions(_ album: String) -> some View {
        Button("重命名") { editingAlbum = album; name = album; showEditor = true }
        Button("删除相册", role: .destructive) { deletingAlbum = album }
    }

    private func perform(_ action: () throws -> Void) {
        do { try action() } catch { errorMessage = error.localizedDescription }
    }
}

struct AlbumArt: View {
    let items: [VaultItem]
    var ratio: CGFloat = 1

    var body: some View {
        if let cover = items.first(where: { $0.isAlbumCover == true }) ?? items.first {
            VaultGridCell(item: cover, ratio: ratio, decorations: false)
        } else {
            RoundedRectangle(cornerRadius: 12).fill(Sky.blue.opacity(0.1)).aspectRatio(ratio, contentMode: .fit)
                .overlay { Image(systemName: "folder").font(.title).foregroundStyle(Sky.blue) }
        }
    }
}

struct VaultGridCell: View {
    @EnvironmentObject private var store: VaultStore
    let item: VaultItem
    var isSelected = false
    var ratio: CGFloat = 1
    var selecting = false
    var decorations = true
    @State private var image: UIImage?

    var body: some View {
        Rectangle()
            .fill(Sky.soft)
            .aspectRatio(ratio, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: item.mediaKind == .video ? "play.rectangle.fill" : "photo")
                        .font(.title2).foregroundStyle(.secondary)
                }
            }
            .overlay(alignment: .bottom) {
                if decorations && (item.isFavorite || item.mediaKind == .video) {
                    HStack(spacing: 4) {
                        if item.isFavorite { Image(systemName: "heart.fill") }
                        if ratio > 2 { Text(item.title).lineLimit(1).font(.headline) }
                        Spacer(minLength: 0)
                        if item.mediaKind == .video {
                            Image(systemName: "play.fill")
                            if let duration = item.videoDuration {
                                Text(String(format: "%d:%02d", Int(duration) / 60, Int(duration) % 60)).monospacedDigit()
                            }
                        }
                    }
                    .font(.caption2.bold()).foregroundStyle(.white).shadow(radius: 2)
                    .padding(.horizontal, 7).padding(.bottom, 6).padding(.top, 15)
                    .background(LinearGradient(colors: [.clear, .black.opacity(0.52)], startPoint: .top, endPoint: .bottom))
                }
            }
            .overlay {
                if ratio > 2 && decorations {
                    Image(systemName: "play.fill").foregroundStyle(.white).frame(width: 42, height: 42)
                        .background(.black.opacity(0.3), in: Circle()).overlay(Circle().stroke(.white.opacity(0.7)))
                }
            }
            .overlay(alignment: .topTrailing) {
                if selecting {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.title2).symbolRenderingMode(.palette)
                        .foregroundStyle(.white, Sky.blue).shadow(radius: 2).padding(7)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: ratio > 1 ? 12 : 4))
            .task(id: item.id) {
                image = nil
                if let data = try? store.thumbnailData(for: item) { image = UIImage(data: data) }
            }
            .accessibilityLabel("\(item.mediaKind == .photo ? "照片" : "视频")，\(item.title)")
            .accessibilityValue([item.albumName, item.note, item.importedAt.formatted(date: .abbreviated, time: .shortened)].compactMap { $0 }.joined(separator: "，"))
            .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

enum VaultPlayback {
    static func makePlayer(url: URL) -> AVPlayer {
        let player = AVPlayer(url: url)
        player.isMuted = true
        player.pause()
        return player
    }
}

struct VaultDetailView: View {
    @EnvironmentObject private var store: VaultStore
    @Environment(\.dismiss) private var dismiss
    @State private var itemID: UUID
    let galleryIDs: [UUID]
    let onLock: () -> Void
    @State private var image: UIImage?
    @State private var player: AVPlayer?
    @State private var videoFile: VaultExport?
    @State private var shareFiles: VaultExport?
    @State private var shareTask: Task<Void, Never>?
    @State private var confirmExport = false
    @State private var confirmDelete = false
    @State private var loadError: String?
    @State private var showEditor = false
    @State private var muted = true
    @Environment(\.verticalSizeClass) private var vertical
    @Environment(\.colorScheme) private var scheme

    init(itemID: UUID, galleryIDs: [UUID], onLock: @escaping () -> Void) {
        _itemID = State(initialValue: itemID)
        self.galleryIDs = galleryIDs
        self.onLock = onLock
    }

    private var item: VaultItem? {
        store.items.first { $0.id == itemID }
    }

    var body: some View {
        Group {
            if let item {
                VStack(spacing: 0) {
                    ZStack {
                        if item.mediaKind == .photo, let image {
                            ZoomableImage(image: image, browse: browse).id(item.id)
                        } else if item.mediaKind == .video, let player {
                            videoPreview(player)
                        } else {
                            ProgressView().tint(item.mediaKind == .video ? .white : Sky.blue)
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    if vertical != .compact { caption(item) }
                    if galleryIDs.count > 1 && vertical != .compact { filmstrip }
                    Divider()
                    actions(item)
                }
                .background((item.mediaKind == .video ? Color.black : Sky.paper).ignoresSafeArea())
                .environment(\.colorScheme, item.mediaKind == .video ? .dark : scheme)
                .tint(item.mediaKind == .video ? .white : Sky.blue)
                .navigationTitle(item.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbarColorScheme(item.mediaKind == .video ? .dark : scheme, for: .navigationBar)
                .toolbarBackground(item.mediaKind == .video ? Color.black : Sky.paper, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbar {
                    ToolbarItemGroup(placement: .navigationBarTrailing) {
                        if let player {
                            Button {
                                muted.toggle()
                                player.isMuted = muted
                            } label: {
                                Image(systemName: muted ? "speaker.slash" : "speaker.wave.2")
                            }
                            .accessibilityLabel(muted ? "开启声音" : "关闭声音")
                            .accessibilityIdentifier("video-mute")
                        }
                        Menu {
                            Button("名称与备注") { showEditor = true }
                            if item.albumName != nil && item.deletedAt == nil {
                                Button("设为相册封面") { tryAction { try store.setCover(item) } }
                            }
                            if let player {
                                Button("播放视频") { player.play() }
                                Button("暂停视频") { player.pause() }
                            }
                            if item.deletedAt != nil {
                                Button("恢复项目") { tryAction { try store.restore(item); dismiss() } }
                            } else {
                            Button {
                                tryAction { try store.toggleFavorite(item) }
                            } label: {
                                Label(item.isFavorite ? "取消收藏" : "收藏", systemImage: item.isFavorite ? "heart.slash" : "heart")
                            }
                            Button(role: .destructive) {
                                confirmDelete = true
                            } label: {
                                Label("移到最近删除", systemImage: "trash")
                            }
                            }
                        } label: {
                            Label("更多", systemImage: "ellipsis.circle")
                                .labelStyle(.iconOnly)
                        }
                        .accessibilityIdentifier("detail-more")
                    }
                }
                .task(id: item.id) { await load(item) }
            } else {
                EmptyStateView("项目不存在", systemImage: "exclamationmark.triangle")
            }
        }
        .sheet(isPresented: $showEditor) {
            if let item { VaultMetadataEditor(item: item, onLock: onLock) }
        }
        .modifier(VaultSharePresenter(files: $shareFiles))
        .confirmationDialog("导出会产生新的可见副本", isPresented: $confirmExport, titleVisibility: .visible) {
            Button("继续导出") {
                guard let item else { return }
                prepareShare(item)
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("保存到系统“照片”会重新公开显示；通过文件或其他 App 分享也会在目标位置留下副本。")
        }
        .confirmationDialog("移到最近删除？", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("移到最近删除", role: .destructive) {
                guard let item else { return }
                tryAction {
                    try store.moveToTrash(item)
                    dismiss()
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("项目将在 30 天后自动永久删除。")
        }
        .alert("无法打开", isPresented: Binding(
            get: { loadError != nil },
            set: { if !$0 { loadError = nil } }
        )) {
            Button("好", role: .cancel) { loadError = nil }
        } message: {
            Text(loadError ?? "未知错误")
        }
        .onDisappear {
            player?.pause()
            cancelSharePreparation()
            if shareFiles == nil && !showEditor { releaseVideo() }
        }
    }

    private func caption(_ item: VaultItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text((item.capturedAt ?? item.importedAt).formatted(date: .abbreviated, time: .shortened))
                    .font(.caption).monospacedDigit().lineLimit(1)
                if let album = item.albumName {
                    Spacer(minLength: 6)
                    Label(album, systemImage: "folder").font(.caption).lineLimit(1)
                }
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            if let note = item.note, !note.isEmpty {
                Text(note).lineLimit(2).font(.subheadline).foregroundStyle(.secondary)
            }
        }.padding(.horizontal, 18).padding(.vertical, 9)
            .contentShape(Rectangle()).onTapGesture { showEditor = true }
    }

    private func videoPreview(_ player: AVPlayer) -> some View {
        GeometryReader { proxy in
            VideoPlayer(player: player)
                .onDisappear { player.pause() }
                .simultaneousGesture(DragGesture(minimumDistance: 36).onEnded { drag in
                    let delta = drag.translation
                    guard drag.startLocation.x > 28, drag.startLocation.y < proxy.size.height - 84,
                          abs(delta.width) >= 70, abs(delta.width) > 2 * abs(delta.height) else { return }
                    browse(delta.width < 0 ? 1 : -1)
                })
        }
    }

    private var filmstrip: some View {
        GeometryReader { proxy in
            ScrollViewReader { reader in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 4) {
                        ForEach(galleryIDs, id: \.self) { id in
                            if let tile = store.items.first(where: { $0.id == id }) {
                                Button { browseTo(id) } label: {
                                    VaultGridCell(item: tile, decorations: false)
                                        .frame(width: 40, height: 40)
                                        .overlay {
                                            if tile.mediaKind == .video {
                                                Image(systemName: "play.fill").font(.caption2)
                                                    .foregroundStyle(.white).shadow(radius: 2)
                                            }
                                        }
                                        .padding(3)
                                        .overlay(RoundedRectangle(cornerRadius: 8)
                                            .stroke(id == itemID ? Sky.blue : .clear, lineWidth: 2))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(tile.title)
                                .accessibilityAddTraits(id == itemID ? .isSelected : [])
                                .id(id)
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .frame(minWidth: proxy.size.width)
                }
                .onAppear { reader.scrollTo(itemID, anchor: .center) }
                .onChange(of: itemID) { id in reader.scrollTo(id, anchor: .center) }
            }
        }
        .frame(height: 56)
    }

    private func actions(_ item: VaultItem) -> some View {
        HStack(spacing: 6) {
            Button(action: onLock) { Label("锁定退出", systemImage: "lock").font(.subheadline.bold()).lineLimit(1) }
                .accessibilityIdentifier("detail-lock")
            Spacer(minLength: 2)
            if shareTask != nil {
                ProgressView().frame(width: 42, height: 44).accessibilityLabel("正在准备导出")
            } else {
                Button { confirmExport = true } label: { Image(systemName: "square.and.arrow.up").frame(width: 42, height: 44) }
                    .accessibilityLabel("导出副本")
            }
            if item.deletedAt == nil {
                Button { tryAction { try store.toggleFavorite(item) } } label: {
                    Image(systemName: item.isFavorite ? "heart.fill" : "heart")
                        .foregroundStyle(item.isFavorite ? Color.pink : Sky.blue)
                        .frame(width: 42, height: 44)
                }.accessibilityLabel(item.isFavorite ? "取消收藏" : "收藏")
                Button { showEditor = true } label: { Image(systemName: "info.circle").frame(width: 42, height: 44) }
                    .accessibilityLabel("项目详情")
                Button { confirmDelete = true } label: { Image(systemName: "trash").frame(width: 42, height: 44) }
                    .accessibilityLabel("删除")
            } else {
                Button("恢复") { tryAction { try store.restore(item); dismiss() } }
            }
        }.font(.title3).padding(.horizontal, 16).frame(minHeight: 53)
    }

    private func load(_ item: VaultItem) async {
        do {
            if item.mediaKind == .video, videoFile != nil, player != nil { return }
            let preview = try await store.exportFiles([item.id])
            guard let url = preview.urls.first, !Task.isCancelled, itemID == item.id, store.isLoaded else {
                preview.cleanup()
                return
            }
            if item.mediaKind == .photo {
                defer { preview.cleanup() }
                let data = try await VaultMediaFile.run { try Data(contentsOf: url) }
                guard !Task.isCancelled, itemID == item.id, store.isLoaded else { return }
                guard let decoded = UIImage(data: data) else {
                    throw ValidationError("照片格式无法读取。")
                }
                image = decoded
            } else {
                videoFile = preview
                muted = true
                player = VaultPlayback.makePlayer(url: url)
            }
        } catch is CancellationError {} catch {
            if !Task.isCancelled, itemID == item.id, store.isLoaded { loadError = error.localizedDescription }
        }
    }

    private func browse(_ offset: Int) {
        guard let current = galleryIDs.firstIndex(of: itemID), galleryIDs.indices.contains(current + offset) else { return }
        browseTo(galleryIDs[current + offset])
    }

    private func browseTo(_ target: UUID) {
        guard target != itemID else { return }
        cancelSharePreparation()
        releaseVideo()
        image = nil
        itemID = target
    }

    private func releaseVideo() {
        player?.pause()
        player = nil
        videoFile?.cleanup()
        videoFile = nil
    }

    private func cancelSharePreparation() {
        shareTask?.cancel()
        shareTask = nil
    }

    private func prepareShare(_ item: VaultItem) {
        guard shareTask == nil, shareFiles == nil else { return }
        player?.pause()
        shareTask = Task {
            defer { if !Task.isCancelled { shareTask = nil } }
            do {
                let files = try await store.exportFiles([item.id])
                guard store.isLoaded, itemID == item.id, !Task.isCancelled else {
                    files.cleanup()
                    return
                }
                shareFiles = files
            } catch is CancellationError {} catch {
                if !Task.isCancelled, store.isLoaded, itemID == item.id { loadError = error.localizedDescription }
            }
        }
    }

    private func tryAction(_ action: () throws -> Void) {
        do { try action() } catch { loadError = error.localizedDescription }
    }
}

private struct ZoomableImage: UIViewRepresentable {
    let image: UIImage
    let browse: (Int) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> UIScrollView {
        let scrollView = UIScrollView()
        scrollView.backgroundColor = .clear
        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = 5
        scrollView.bouncesZoom = true
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.delegate = context.coordinator

        let imageView = UIImageView(image: image)
        imageView.contentMode = .scaleAspectFit
        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.isAccessibilityElement = true
        imageView.accessibilityLabel = "私人照片"
        imageView.accessibilityIdentifier = "preview-photo-content"
        scrollView.addSubview(imageView)

        NSLayoutConstraint.activate([
            imageView.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            imageView.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            imageView.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            imageView.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
            imageView.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor)
        ])

        context.coordinator.imageView = imageView
        context.coordinator.reduceMotion = reduceMotion
        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.didDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)
        for direction in [UISwipeGestureRecognizer.Direction.left, .right] {
            let swipe = UISwipeGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.didSwipe(_:)))
            swipe.direction = direction
            swipe.delegate = context.coordinator
            scrollView.addGestureRecognizer(swipe)
        }
        return scrollView
    }

    func updateUIView(_ scrollView: UIScrollView, context: Context) {
        context.coordinator.imageView?.image = image
        context.coordinator.reduceMotion = reduceMotion
        context.coordinator.browse = browse
    }

    final class Coordinator: NSObject, UIScrollViewDelegate, UIGestureRecognizerDelegate {
        weak var imageView: UIImageView?
        var reduceMotion = false
        var browse: ((Int) -> Void)?

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let scroll = gestureRecognizer.view as? UIScrollView else { return false }
            // Leave edge-back navigation and panning a magnified photo to UIKit.
            return touch.location(in: scroll).x > 28 && scroll.zoomScale <= scroll.minimumZoomScale + 0.01
        }

        @objc func didSwipe(_ recognizer: UISwipeGestureRecognizer) {
            guard let scroll = recognizer.view as? UIScrollView, !scroll.isZooming,
                  scroll.zoomScale <= scroll.minimumZoomScale + 0.01 else { return }
            browse?(recognizer.direction == .left ? 1 : -1)
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            imageView
        }

        @objc func didDoubleTap(_ recognizer: UITapGestureRecognizer) {
            guard let scrollView = recognizer.view as? UIScrollView,
                  let imageView else { return }

            if scrollView.zoomScale > scrollView.minimumZoomScale + 0.01 {
                scrollView.setZoomScale(scrollView.minimumZoomScale, animated: !reduceMotion)
                return
            }

            let targetScale = min(2, scrollView.maximumZoomScale)
            let point = recognizer.location(in: imageView)
            let size = CGSize(
                width: scrollView.bounds.width / targetScale,
                height: scrollView.bounds.height / targetScale
            )
            let rect = CGRect(
                x: point.x - size.width / 2,
                y: point.y - size.height / 2,
                width: size.width,
                height: size.height
            )
            scrollView.zoom(to: rect, animated: !reduceMotion)
        }
    }
}

private struct RecentlyDeletedView: View {
    @EnvironmentObject private var store: VaultStore
    @Environment(\.dismiss) private var dismiss
    @State private var confirmEmpty = false
    @State private var itemToDeletePermanently: VaultItem?
    @State private var errorMessage: String?
    @State private var previewItem: VaultItem?
    let onLock: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Label("私人空间保留 30 天，与系统「最近删除」分开。", systemImage: "trash")
                    .font(.subheadline).foregroundStyle(Sky.blue)
                if store.deletedItems.isEmpty {
                    EmptyStateView("最近删除为空", systemImage: "trash")
                        .listRowBackground(Color.clear)
                } else {
                    ForEach(store.deletedItems) { item in
                        HStack {
                            Button { previewItem = item } label: {
                                VaultGridCell(item: item).frame(width: 64, height: 64).clipped()
                            }
                            .accessibilityLabel("预览 \(item.title)")
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.title).lineLimit(2)
                                Text("剩余 \(item.remainingTrashDays) 天").font(.caption).foregroundStyle(item.remainingTrashDays <= 3 ? Color.red : Color.secondary)
                                if let deletedAt = item.deletedAt {
                                    Text("删除于 \(deletedAt.formatted(date: .abbreviated, time: .shortened))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Menu {
                                Button("恢复") { perform { try store.restore(item) } }
                                Button("永久删除", role: .destructive) {
                                    itemToDeletePermanently = item
                                }
                            } label: {
                                Label("更多操作", systemImage: "ellipsis.circle")
                                    .labelStyle(.iconOnly)
                            }
                        }
                    }
                }
            }
            .navigationTitle("最近删除")
            .safeAreaInset(edge: .bottom) { VaultLockBar(onLock: onLock) }
            .sheet(item: $previewItem) { item in
                NavigationStack {
                    VaultDetailView(itemID: item.id, galleryIDs: store.deletedItems.map(\.id), onLock: onLock)
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("完成") { previewItem = nil } } }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
                if !store.deletedItems.isEmpty {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Menu("批量操作") {
                            Button("全部恢复") { perform { try store.restoreAllTrash() } }
                            Button("全部删除", role: .destructive) { confirmEmpty = true }
                        }
                    }
                }
            }
            .confirmationDialog("永久删除全部项目？", isPresented: $confirmEmpty, titleVisibility: .visible) {
                Button("永久删除", role: .destructive) { perform { try store.emptyTrash() } }
                Button("取消", role: .cancel) {}
            } message: {
                Text("此操作无法撤销。")
            }
            .confirmationDialog(
                "永久删除此项目？",
                isPresented: Binding(
                    get: { itemToDeletePermanently != nil },
                    set: { if !$0 { itemToDeletePermanently = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("永久删除", role: .destructive) {
                    guard let item = itemToDeletePermanently else { return }
                    itemToDeletePermanently = nil
                    perform { try store.deletePermanently(item) }
                }
                Button("取消", role: .cancel) { itemToDeletePermanently = nil }
            } message: {
                Text("此操作无法撤销。")
            }
            .alert("操作失败", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("好", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "未知错误")
            }
        }
    }

    private func perform(_ action: () throws -> Void) {
        do { try action() } catch { errorMessage = error.localizedDescription }
    }
}

private struct VaultManagementView: View {
    @State private var originals = false
    @State private var trash = false
    @EnvironmentObject private var store: VaultStore
    @Environment(\.dismiss) private var dismiss
    let onLock: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("本机媒体占用", systemImage: "square.stack.3d.up").font(.subheadline)
                            Text(ByteCountFormatter.string(fromByteCount: store.items.reduce(Int64(0)) { $0 + Int64($1.byteCount) }, countStyle: .file))
                                .font(.largeTitle.bold()).lineLimit(1).minimumScaleFactor(0.6)
                            VaultCounts(items: store.activeItems)
                        }
                        Spacer()
                        Image(systemName: "checkmark.shield").font(.largeTitle).foregroundStyle(Sky.blue)
                    }.padding(.vertical, 14)
                }.listRowBackground(Sky.blue.opacity(0.085))
                Section("安全") {
                    NavigationLink("修改口令") { ChangePasscodeView() }
                    NavigationLink("面容 ID / 触控 ID") { VaultBiometricSettings() }
                }
                Section("管理") {
                    Button { originals = true } label: { Label("系统原件", systemImage: "photo") }
                    Button { trash = true } label: { Label("最近删除（\(store.deletedItems.count) 项）", systemImage: "trash") }
                    NavigationLink("使用说明") { VaultUsageHelp() }
                }
            }
            .sheet(isPresented: $originals) { VaultOriginalsView(onLock: onLock) }
            .sheet(isPresented: $trash) { RecentlyDeletedView(onLock: onLock) }
            .navigationTitle("管理私人空间")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .safeAreaInset(edge: .bottom) { VaultLockBar(onLock: onLock) }
    }
}

private struct ChangePasscodeView: View {
    @EnvironmentObject private var authStore: VaultAuthStore
    @State private var current = ""
    @State private var new = ""
    @State private var confirmation = ""
    @State private var hint = ""
    @State private var message: String?

    private var trimmedHint: String {
        hint.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canChange: Bool {
        !current.isEmpty
            && VaultAuthStore.isValidPasscode(new)
            && new == confirmation
            && (trimmedHint.isEmpty || !trimmedHint.localizedCaseInsensitiveContains(new))
    }

    var body: some View {
        Form {
            Section {
                SecureField("当前口令", text: $current)
                    .keyboardType(.numberPad)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("新口令", text: $new)
                    .keyboardType(.numberPad)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("再次输入新口令", text: $confirmation)
                    .keyboardType(.numberPad)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("新提示词（可选）", text: $hint)
                if !new.isEmpty && !VaultAuthStore.isValidPasscode(new) {
                    validationLabel("新口令至少需要 4 位数字。")
                } else if !confirmation.isEmpty && new != confirmation {
                    validationLabel("两次输入的新口令不一致。")
                } else if !new.isEmpty
                            && !trimmedHint.isEmpty
                            && trimmedHint.localizedCaseInsensitiveContains(new) {
                    validationLabel("提示词不能包含完整口令。")
                }
            }
            Button("修改口令") { change() }
                .disabled(!canChange)
        }
        .navigationTitle("修改口令")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if hint.isEmpty { hint = authStore.hint }
        }
        .alert("修改口令", isPresented: Binding(
            get: { message != nil },
            set: { if !$0 { message = nil } }
        )) {
            Button("好", role: .cancel) { message = nil }
        } message: {
            Text(message ?? "")
        }
    }

    private func validationLabel(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.circle.fill")
            .font(.footnote)
            .foregroundStyle(.red)
    }

    private func change() {
        do {
            try authStore.changePasscode(
                current: current,
                new: new,
                confirmation: confirmation,
                hint: trimmedHint
            )
            current = ""
            new = ""
            confirmation = ""
            message = "口令已更新。私人媒体无需重新导入。"
        } catch {
            message = error.localizedDescription
        }
    }
}

private struct CameraPicker: UIViewControllerRepresentable {
    @Environment(\.dismiss) private var dismiss
    let onImage: (UIImage) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.cameraCaptureMode = .photo
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(parent: CameraPicker) { self.parent = parent }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            if let image = info[.originalImage] as? UIImage {
                parent.onImage(image)
            }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}
