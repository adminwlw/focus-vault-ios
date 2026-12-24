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
    @State private var movingIDs: Set<UUID> = []
    @State private var newAlbumName = ""
    @State private var sortOrder: VaultSortOrder = .importedNewest
    @State private var isSelecting = false
    @State private var selectedIDs: Set<UUID> = []
    @State private var confirmBatchDelete = false
    @State private var searchText = ""
    @State private var compactHeader = false
    @State private var browserScrollOffset: CGFloat = 0
    @State private var searchRequest = 0
    @State private var dateScope: VaultDateScope = .all
    @State private var selectedDay: Date?
    @State private var dateInput = Date()
    @State private var showDatePicker = false
    @State private var showOriginals = false
    @State private var confirmBatchExport = false
    @State private var batchDestination: VaultExportDestination?
    @State private var batchShare: VaultExport?
    let onLock: () -> Void

    private var moving: Bool { !movingIDs.isEmpty }
    private var showingAlbumGrid: Bool { moving || showAlbums }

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
        guard sortOrder == .capturedNewest else { return filtered }
        return filtered.sorted { ($0.capturedAt ?? $0.importedAt) > ($1.capturedAt ?? $1.importedAt) }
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
            .alert(L("新建相册"), isPresented: $showNewAlbum) {
                TextField(L("相册名称"), text: $newAlbumName)
                    .accessibilityIdentifier("album-name")
                Button(L("取消"), role: .cancel) { newAlbumName = "" }
                Button(showAlbums ? L("保存") : L("创建")) {
                    tryAction {
                        let album = try store.createAlbum(newAlbumName, moving: movingIDs)
                        newAlbumName = ""
                        if showAlbums { searchText = "" }
                        else { openAlbum(album) }
                    }
                }
                .disabled(newAlbumName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .alert(L("操作失败"), isPresented: errorAlertBinding) {
                Button(L("好"), role: .cancel) { store.errorMessage = nil }
            } message: {
                Text(store.errorMessage ?? L("未知错误"))
            }
            .modifier(VaultSharePresenter(destination: $batchDestination, files: $batchShare,
                                          ids: selectedIDs, onLock: onLock, onPrepared: finishSelection))
    }

    private var presentedNavigation: some View {
        navigationView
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
                sourceSheet.presentationDetents([.large])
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
            .sheet(isPresented: $showDatePicker) {
                NavigationStack {
                    ScrollView {
                        DatePicker(L("定位日期"), selection: $dateInput, displayedComponents: .date)
                            .datePickerStyle(.graphical).padding()
                    }
                        .navigationTitle(L("按日期查找"))
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button(L("取消")) { showDatePicker = false } }
                            ToolbarItem(placement: .confirmationAction) {
                                Button(L("查看当天")) { selectedDay = dateInput; dateScope = .all; showDatePicker = false }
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
        case .album: newAlbumName = ""; showNewAlbum = true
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
                    Text(title).font(.headline).fixedSize(horizontal: false, vertical: true)
                    Text(detail).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.secondary).font(.caption)
            }.padding(.vertical, 5).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private var sourceSheet: some View {
        NavigationStack {
            List {
                sourceRow(.photos, L("从照片选择"), L("选择照片和视频"), "photo")
                    .accessibilityIdentifier("source-photos")
                sourceRow(.camera, L("拍摄"), L("直接保存到私人空间"), "camera")
                    .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))
                sourceRow(.files, L("从文件选择"), L("保留来源文件"), "doc")
                sourceRow(.album, L("新建相册"), L("为照片和视频分组"), "folder.badge.plus")
            }
            .listStyle(.plain)
            .navigationTitle(L("添加项目")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("取消")) { showSource = false } } }
            .safeAreaInset(edge: .bottom) { VaultLockBar(onLock: onLock) }
        }
    }

    private func browseAlbums() {
        searching = false
        selectedAlbum = nil
        clearFilters()
        showAlbums = true
    }

    private func openAlbum(_ album: String?) {
        searching = false
        showAlbums = false
        movingIDs.removeAll()
        selectedAlbum = album
        clearFilters()
    }

    private func chooseAlbum(_ album: String?) {
        tryAction {
            if moving { try store.assign(movingIDs, toAlbum: album) }
            openAlbum(album)
        }
    }

    private var albumBrowser: some View {
        VStack(alignment: .leading, spacing: 14) {
            if moving && store.activeItems.contains(where: { movingIDs.contains($0.id) && $0.albumName != nil }) {
                Button(L("移出当前相册")) { chooseAlbum(nil) }
                    .font(.subheadline)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .trailing)
            }
            VaultAlbumGrid(query: moving ? "" : searchText, editable: !moving) { album in
                chooseAlbum(album)
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 16)
        .accessibilityIdentifier(moving ? "vault-move-grid" : "vault-album-grid")
    }

    private var browserScroll: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(spacing: 0) {
                    Color.clear.frame(height: 0).id("vault-browser-top")
                    VStack(spacing: 0) {
                        if showsSpaceHeader {
                            spaceHeader
                        } else if !isSelecting && !moving && vertical != .compact {
                            VaultCounts(items: albumItems)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 21).padding(.bottom, 10)
                        }
                        if !isSelecting && !moving {
                            searchBar.id("vault-browser-search")
                        }
                    }
                    .background(ScrollOffsetProbe(offset: $browserScrollOffset))
                    LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                        Section {
                            if hasFilters && !showAlbums && !isSelecting && !moving { filterSummary }
                            if showingAlbumGrid { albumBrowser }
                            else { vaultContent }
                        } header: {
                            if !isSelecting && !moving {
                                filterBar
                                    .background(Sky.paper)
                            }
                        }
                    }
                }
            }
            .coordinateSpace(name: "vault-browser-scroll")
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: browserScrollOffset) { offset in
                let compact = offset > 130
                if compactHeader != compact { compactHeader = compact }
            }
            .onChange(of: searchRequest) { _ in
                reader.scrollTo("vault-browser-search", anchor: .top)
                DispatchQueue.main.async { searching = true }
            }
            .onChange(of: selectedAlbum) { _ in reader.scrollTo("vault-browser-top", anchor: .top) }
            .onChange(of: showAlbums) { _ in reader.scrollTo("vault-browser-top", anchor: .top) }
            .onChange(of: isSelecting) { _ in reader.scrollTo("vault-browser-top", anchor: .top) }
        }
    }

    private var showsSpaceHeader: Bool {
        selectedAlbum == nil && !moving && !isSelecting
    }

    private var spaceHeader: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L("私人空间"))
                    .font(.largeTitle.bold())
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("vault-title")
                if vertical != .compact {
                    VaultCounts(items: albumItems)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                searching = false
                showManagement = true
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("管理私人空间"))
            .accessibilityIdentifier("vault-settings")
        }
        .padding(.leading, 21)
        .padding(.trailing, 10)
        .padding(.bottom, vertical == .compact ? 4 : 10)
    }

    private var navigationView: some View {
        NavigationStack(path: $path) {
            browserScroll
                .contentShape(Rectangle())
                .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { value in
                    guard path.isEmpty, !store.isBusy, !moving,
                          VaultGridSelection.canExit(startX: value.startLocation.x,
                                                     translation: value.translation,
                                                     selecting: isSelecting) else { return }
                    onLock()
                })
            .accessibilityAction(.escape) {
                if moving { movingIDs.removeAll() }
                else if isSelecting { finishSelection() }
                else if showAlbums { openAlbum(nil) }
                else { onLock() }
            }
            .navigationTitle(moving ? L("移动到相册") : (selectedAlbum ?? (isSelecting ? L("私人空间") : "")))
            .navigationBarTitleDisplayMode(isSelecting && selectedAlbum == nil && !moving ? .large : .inline)
            .navigationDestination(for: VaultItem.self) { item in
                VaultDetailView(itemID: item.id, galleryIDs: visibleItems.map(\.id), onLock: onLock)
            }
            .toolbar {
                vaultToolbar
                if compactHeader && showsSpaceHeader {
                    ToolbarItem(placement: .principal) {
                        Text(L("私人空间")).font(.headline).accessibilityAddTraits(.isHeader)
                    }
                }
            }

            .overlay {
                if store.isBusy {
                    ZStack {
                        Color.black.opacity(0.18).ignoresSafeArea()
                        VStack(spacing: 16) {
                            ProgressView(L("正在安全导入…"))
                            if let progress = store.importProgress {
                                Text(L("已处理 %@ / %@ 项", String(describing: progress.completed), String(describing: progress.total))).font(.subheadline.monospacedDigit())
                                Text(progress.currentName).font(.caption).lineLimit(2)
                            }
                            Button(store.importProgress?.cancelling == true ? L("正在取消…") : L("取消")) {
                                store.cancelImport()
                            }
                            .disabled(store.importProgress?.cancelling == true)
                            Button(L("锁定退出"), action: onLock)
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
        }
        .safeAreaInset(edge: .bottom) {
            if path.isEmpty {
                if showingAlbumGrid { VaultLockBar(onLock: onLock) }
                else if isSelecting { selectionBar }
                else { quickBar }
            }
        }
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(showAlbums ? L("搜索相册") : L("搜索名称、备注或日期"), text: $searchText)
                    .focused($searching)
                    .submitLabel(.search).onSubmit { searching = false }
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("vault-search")
                if !searchText.isEmpty {
                    Button { searchText = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .accessibilityLabel(L("清空搜索"))
                }
            }
            .font(.subheadline).padding(.horizontal, 12).frame(minHeight: 42)
            .background(Sky.soft, in: RoundedRectangle(cornerRadius: 14))
            if searching {
                Button(L("取消")) { searching = false; searchText = "" }
            } else if !showAlbums {
                Menu {
                    Picker(L("排序"), selection: $sortOrder) {
                        ForEach(VaultSortOrder.allCases) { order in Text(L(order.rawValue)).tag(order) }
                    }
                    dateMenuItems
                } label: { SkySymbol(icon: "slider.horizontal.3") }
                .accessibilityLabel(L("排序和筛选"))
            }
        }.padding(.horizontal, 19).padding(.bottom, 6)
    }

    @ViewBuilder private var dateMenuItems: some View {
        ForEach(VaultDateScope.allCases) { scope in
            Button(L(scope.rawValue)) { selectedDay = nil; dateScope = scope }
        }
        Button(L("选择日期…")) { showDatePicker = true }
    }

    private func tab(_ text: String, active: Bool, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            VStack(spacing: compactHeader ? 5 : 10) {
                Text(text).font((compactHeader ? Font.subheadline : Font.body).weight(active ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.65)
                    .foregroundStyle(active ? Sky.blue : Color.secondary)
                Capsule().fill(active ? Sky.blue : .clear).frame(width: 25, height: 3)
            }.frame(maxWidth: .infinity, minHeight: compactHeader ? 36 : 41, alignment: .bottom).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
    }

    private func filterMedia(_ kind: VaultMediaKind?) {
        if showAlbums { openAlbum(nil) }
        mediaFilter = kind
        favoritesOnly = kind == nil
    }

    private var filterBar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                tab(L("全部"), active: !showAlbums && mediaFilter == nil && !favoritesOnly && selectedAlbum == nil) {
                    openAlbum(nil)
                }
                tab(L("照片"), active: mediaFilter == .photo) { filterMedia(.photo) }
                tab(L("视频"), active: mediaFilter == .video) { filterMedia(.video) }
                tab(L("收藏"), active: favoritesOnly) { filterMedia(nil) }
                tab(L("相册"), active: showAlbums || (selectedAlbum != nil && mediaFilter == nil && !favoritesOnly),
                    perform: browseAlbums)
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
                    Text(isSelecting ? (ids.isSubset(of: selectedIDs) ? L("取消当天") : L("全选当天")) : L("选择"))
                    Image(systemName: "checkmark.circle")
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Sky.blue)
                .padding(.horizontal, 12)
                .frame(minWidth: 78, minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("vault-select-day")
        }
        .padding(.leading, 19).padding(.trailing, 7)
        .frame(minHeight: 48)
        .background(Sky.paper)
        .zIndex(1)
    }

    @ViewBuilder
    private var vaultContent: some View {
        let items = visibleItems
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
                        Label(hasFilters ? L("清除筛选") : L("添加照片或视频"), systemImage: hasFilters ? "xmark" : "plus")
                    }.buttonStyle(SkyAction()).padding(.top, 10)
                }.frame(maxWidth: 470).padding(24).padding(.top, 20).frame(maxWidth: .infinity)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(grouped(items)) { day in
                        dayHeader(day)
                        if mediaFilter == .video && selectedAlbum == nil {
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
            .accessibilityAddTraits(selectedIDs.contains(item.id) ? .isSelected : [])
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
            Label(item.isFavorite ? L("取消收藏") : L("标为收藏"), systemImage: item.isFavorite ? "heart.slash" : "heart")
        }
        if item.albumName != nil {
            Button { tryAction { try store.setCover(item) } } label: { Label(L("设为相册封面"), systemImage: "photo") }
        }
        Button { searching = false; movingIDs = [item.id] } label: {
            Label(L("移动到相册"), systemImage: "folder")
        }
        Button(role: .destructive) {
            tryAction { try store.moveToTrash(item) }
        } label: {
            Label(L("移到最近删除"), systemImage: "trash")
        }
    }

    @ToolbarContentBuilder
    private var vaultToolbar: some ToolbarContent {
        ToolbarItem(placement: .navigationBarLeading) {
            if compactHeader && showsSpaceHeader {
                Button {
                    searching = false
                    showManagement = true
                } label: {
                    Image(systemName: "gearshape")
                }
                .accessibilityLabel(L("管理私人空间"))
                .accessibilityIdentifier("vault-compact-settings")
            } else if moving {
                Button(L("取消")) { movingIDs.removeAll() }
            } else if isSelecting {
                Button(L("取消")) { finishSelection() }
            } else if selectedAlbum != nil {
                Button(L("相册"), action: browseAlbums)
            }
        }
        ToolbarItemGroup(placement: .navigationBarTrailing) {
            if showingAlbumGrid {
                Button {
                    searching = false
                    newAlbumName = ""
                    showNewAlbum = true
                } label: {
                    Label(L("新建相册"), systemImage: "folder.badge.plus").labelStyle(.titleAndIcon)
                }
                .accessibilityIdentifier("albums-create")
            } else if isSelecting {
                Button(selectedIDs.count == visibleItems.count ? L("取消全选") : L("全选")) {
                    selectedIDs = selectedIDs.count == visibleItems.count ? [] : Set(visibleItems.map(\.id))
                }
            } else {
                if compactHeader {
                    Button { searchRequest += 1 } label: {
                        Image(systemName: "magnifyingglass")
                    }
                    .accessibilityLabel(L("搜索名称、备注或日期"))
                    .accessibilityIdentifier("vault-compact-search")
                }
                vaultMenu
                Button { searching = false; showSource = true } label: { SkySymbol(icon: "plus", prominent: true) }
                    .accessibilityIdentifier("vault-import").accessibilityLabel(L("添加项目"))
                    .disabled(store.isBusy)
            }
        }
    }

    private var vaultMenu: some View {
        Menu {
            Button {
                newAlbumName = ""
                showNewAlbum = true
            } label: {
                Label(L("新建相册"), systemImage: "folder.badge.plus")
            }
            Button {
                showCamera = true
            } label: {
                Label(L("拍照"), systemImage: "camera")
            }
            .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))

            Divider()
            Menu(L("排序")) {
                ForEach(VaultSortOrder.allCases) { order in
                    Button {
                        sortOrder = order
                    } label: {
                        if sortOrder == order {
                            Label(L(order.rawValue), systemImage: "checkmark")
                        } else {
                            Text(L(order.rawValue))
                        }
                    }
                }
            }

            Divider()
            Button(action: beginSelection) {
                Label(L("选择项目"), systemImage: "checkmark.circle")
            }
            .disabled(visibleItems.isEmpty)
            Button {
                showTrash = true
            } label: {
                Label(L("最近删除"), systemImage: "trash")
            }
            Button { showOriginals = true } label: {
                Label(L("系统原件（%@ 项待确认）", String(describing: store.pendingOriginalItems.count)), systemImage: "photo.badge.checkmark")
            }
            .accessibilityIdentifier("vault-originals")
        } label: {
            Label(L("更多"), systemImage: "ellipsis")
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

    private var emptyTitle: String {
        if hasFilters { return L("没有符合条件的项目") }
        if favoritesOnly { return L("还没有收藏") }
        if let selectedAlbum { return L("“%@”为空", String(describing: selectedAlbum)) }
        return L("存入第一张照片")
    }

    private var emptyDescription: String {
        if hasFilters { return L("换个关键词或清除筛选试试，其他照片和视频仍保留在当前相册中。") }
        return L("照片和视频会保存在这台 iPhone 上。卸载 App 前，请先导出要保留的内容。")
    }

    private func tryAction(_ action: () throws -> Void) {
        do { try action() } catch { store.errorMessage = error.localizedDescription }
    }

    private func requestPhotoImport() {
        pickerItems = []
        showPhotoPicker = true
    }

    private var selectionBar: some View {
        HStack(spacing: 4) {
            Button {
                tryAction {
                    try store.setFavorite(selectedIDs, value: true)
                    finishSelection()
                }
            } label: { Label(L("标为收藏"), systemImage: "heart") }
            Button { movingIDs = selectedIDs } label: {
                Label(L("移动"), systemImage: "folder")
            }
            Button { confirmBatchExport = true } label: {
                Label(L("导出"), systemImage: "square.and.arrow.up")
            }
            .vaultExportMenu(isPresented: $confirmBatchExport, count: selectedIDs.count,
                             destination: $batchDestination)
            Button(role: .destructive) { confirmBatchDelete = true } label: {
                Label(L("删除"), systemImage: "trash")
            }
            .vaultTrashMenu(isPresented: $confirmBatchDelete, count: selectedIDs.count) {
                tryAction {
                    try store.moveToTrash(selectedIDs)
                    finishSelection()
                }
            }
        }
        .labelStyle(VaultBottomActionStyle())
        .disabled(selectedIDs.isEmpty)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial)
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
            Text([favoritesOnly ? L("收藏") : nil, mediaFilter == .photo ? L("照片") : mediaFilter == .video ? L("视频") : nil,
                  dateScope != .all ? L(dateScope.rawValue) : nil,
                  selectedDay?.formatted(date: .numeric, time: .omitted), searchText.isEmpty ? nil : L("搜索：%@", String(describing: searchText))]
                .compactMap { $0 }.joined(separator: " · "))
                .font(.caption).foregroundStyle(.secondary).lineLimit(2)
            Spacer()
            Button(L("清除"), action: clearFilters).font(.caption)
        }
        .padding(.horizontal, 16).padding(.bottom, 8)
    }

    private var quickBar: some View {
        HStack {
            Button(action: onLock) { Label(L("锁定退出"), systemImage: "lock.fill") }
                .accessibilityIdentifier("vault-lock")
            Spacer()
            Menu { dateMenuItems } label: {
                Label(L("日期"), systemImage: "calendar").labelStyle(.iconOnly)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }.accessibilityIdentifier("vault-calendar")
            Button(action: beginSelection) {
                Text(L("选择")).frame(minWidth: 52, minHeight: 44).contentShape(Rectangle())
            }
            .disabled(visibleItems.isEmpty).accessibilityIdentifier("vault-select")
        }
        .frame(minHeight: 44)
        .padding(.horizontal, 20).padding(.vertical, 6)
        .background(.regularMaterial)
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

struct AlbumArt: View {
    let items: [VaultItem]

    var body: some View {
        if let cover = items.first(where: { $0.isAlbumCover == true }) ?? items.first {
            VaultGridCell(item: cover, decorations: false)
        } else {
            RoundedRectangle(cornerRadius: 12).fill(Sky.blue.opacity(0.1)).aspectRatio(1, contentMode: .fit)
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
                    Image(uiImage: image).resizable().scaledToFill().allowsHitTesting(false)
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
            .contentShape(Rectangle())
            .task(id: item.id) {
                image = nil
                if let data = try? await store.thumbnailData(for: item) { image = UIImage(data: data) }
            }
            .accessibilityLabel("\(item.mediaKind == .photo ? L("单张照片") : L("单个视频"))\(L("朗读分隔符"))\(item.title)")
            .accessibilityValue([item.albumName, item.note, item.importedAt.formatted(date: .abbreviated, time: .shortened)].compactMap { $0 }.joined(separator: L("朗读分隔符")))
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
    @State private var photoFocus: CGPoint?
    @State private var player: AVPlayer?
    @State private var shareFiles: VaultExport?
    @State private var confirmExport = false
    @State private var exportDestination: VaultExportDestination?
    @State private var confirmDelete = false
    @State private var confirmMoreDelete = false
    @State private var loadError: String?
    @State private var showEditor = false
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
                            ZoomableImage(image: image, focus: $photoFocus, browse: browse, close: returnToList)
                                .id(item.id)
                        } else if item.mediaKind == .video, let player {
                            videoPreview(player)
                        } else {
                            ProgressView().tint(item.mediaKind == .video ? .white : Sky.blue)
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    if photoFocus == nil {
                        if vertical != .compact { caption(item) }
                        if galleryIDs.count > 1 && vertical != .compact { filmstrip }
                        Divider()
                        actions(item)
                    }
                }
                .ignoresSafeArea(.container, edges: photoFocus == nil ? [] : .all)
                .background((item.mediaKind == .video || photoFocus != nil ? Color.black : Sky.paper).ignoresSafeArea())
                .toolbar(photoFocus == nil ? .visible : .hidden, for: .navigationBar)
                .statusBarHidden(photoFocus != nil)
                .persistentSystemOverlays(photoFocus == nil ? .automatic : .hidden)
                .accessibilityAction(.escape, returnToList)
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
                            VaultVideoSoundButton(player: player)
                                .id(ObjectIdentifier(player))
                        }
                        Menu {
                            Button(L("名称与备注")) { showEditor = true }
                            if item.albumName != nil && item.deletedAt == nil {
                                Button(L("设为相册封面")) { tryAction { try store.setCover(item) } }
                            }
                            if let player {
                                Button(L("播放视频")) { player.play() }
                                Button(L("暂停视频")) { player.pause() }
                            }
                            if item.deletedAt != nil {
                                Button(L("恢复项目")) { tryAction { try store.restore(item); dismiss() } }
                            } else {
                                Button {
                                    tryAction { try store.toggleFavorite(item) }
                                } label: {
                                    Label(item.isFavorite ? L("取消收藏") : L("标为收藏"), systemImage: item.isFavorite ? "heart.slash" : "heart")
                                }
                                Button(role: .destructive) {
                                    confirmMoreDelete = true
                                } label: {
                                    Label(L("移到最近删除"), systemImage: "trash")
                                }
                            }
                        } label: {
                            Label(L("更多"), systemImage: "ellipsis.circle")
                                .labelStyle(.iconOnly)
                        }
                        .accessibilityIdentifier("detail-more")
                        .vaultTrashMenu(isPresented: $confirmMoreDelete) { trash(item) }
                    }
                }
                .task(id: item.id) { await load(item) }
            } else {
                EmptyStateView(L("项目不存在"), systemImage: "exclamationmark.triangle")
            }
        }
        .sheet(isPresented: $showEditor) {
            if let item { VaultMetadataEditor(item: item, onLock: onLock) }
        }
        .modifier(VaultSharePresenter(destination: $exportDestination, files: $shareFiles,
                                      ids: [itemID], onLock: onLock))
        .alert(L("无法打开"), isPresented: Binding(
            get: { loadError != nil },
            set: { if !$0 { loadError = nil } }
        )) {
            Button(L("好"), role: .cancel) { loadError = nil }
        } message: {
            Text(loadError ?? L("未知错误"))
        }
        .onDisappear {
            player?.pause()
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

    private func returnToList() {
        guard !confirmExport, shareFiles == nil, !showEditor, !confirmDelete, !confirmMoreDelete else { return }
        player?.pause()
        dismiss()
    }

    private func videoPreview(_ player: AVPlayer) -> some View {
        GeometryReader { proxy in
            VideoPlayer(player: player)
                .onAppear {
                    player.pause()
                    player.isMuted = true
                }
                .onDisappear { player.pause() }
                .simultaneousGesture(DragGesture(minimumDistance: 36).onEnded { drag in
                    let delta = drag.translation
                    guard drag.startLocation.x > 28, drag.startLocation.y < proxy.size.height - 84 else { return }
                    if VaultPhotoLayout.returnsToList(delta, height: proxy.size.height) {
                        returnToList()
                    } else if abs(delta.width) >= 70, abs(delta.width) > 2 * abs(delta.height) {
                        browse(delta.width < 0 ? 1 : -1)
                    }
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

    private func trash(_ item: VaultItem) {
        guard item.id == itemID, item.deletedAt == nil else { return }
        tryAction {
            try store.moveToTrash(item)
            dismiss()
        }
    }

    private func actions(_ item: VaultItem) -> some View {
        HStack(spacing: 6) {
            Button(action: onLock) {
                Label(L("锁定退出"), systemImage: "lock")
                    .font(.subheadline.bold()).lineLimit(2).minimumScaleFactor(0.8)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityIdentifier("detail-lock")
            Spacer(minLength: 2)
            Button {
                player?.pause()
                confirmExport = true
            } label: {
                detailIcon("square.and.arrow.up")
            }
            .accessibilityLabel(L("导出副本"))
            .vaultExportMenu(isPresented: $confirmExport, count: 1, destination: $exportDestination)
            if item.deletedAt == nil {
                Button { tryAction { try store.toggleFavorite(item) } } label: {
                    detailIcon(item.isFavorite ? "heart.fill" : "heart")
                        .foregroundStyle(item.isFavorite ? Color.pink : Sky.blue)
                }.accessibilityLabel(item.isFavorite ? L("取消收藏") : L("标为收藏"))
                Button { showEditor = true } label: { detailIcon("info.circle") }
                    .accessibilityLabel(L("项目详情"))
                Button { confirmDelete = true } label: { detailIcon("trash") }
                    .accessibilityLabel(L("删除"))
                    .vaultTrashMenu(isPresented: $confirmDelete) { trash(item) }
            } else {
                Button(L("恢复")) { tryAction { try store.restore(item); dismiss() } }
            }
        }.font(.title3).padding(.horizontal, 16).frame(minHeight: 53)
    }

    private func detailIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 20, weight: .regular))
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }

    private func load(_ item: VaultItem) async {
        do {
            if item.mediaKind == .video, player != nil { return }
            let url = try store.previewURL(for: item)
            guard !Task.isCancelled, itemID == item.id else { return }
            if item.mediaKind == .photo {
                let data = try await VaultMediaFile.run { try Data(contentsOf: url) }
                guard !Task.isCancelled, itemID == item.id, store.isLoaded else { return }
                guard let decoded = UIImage(data: data) else {
                    throw ValidationError(L("照片格式无法读取。"))
                }
                image = decoded
            } else {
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
        releaseVideo()
        photoFocus = nil
        image = nil
        itemID = target
    }

    private func releaseVideo() {
        player?.pause()
        player = nil
    }

    private func tryAction(_ action: () throws -> Void) {
        do { try action() } catch { loadError = error.localizedDescription }
    }
}

private struct RecentlyDeletedView: View {
    @EnvironmentObject private var store: VaultStore
    @Environment(\.dismiss) private var dismiss
    @State private var confirmEmpty = false
    @State private var permanentDeleteID: UUID?
    @State private var errorMessage: String?
    @State private var previewItem: VaultItem?
    let onLock: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Label(L("私人空间保留 30 天，与系统「最近删除」分开。"), systemImage: "trash")
                    .font(.subheadline).foregroundStyle(Sky.blue)
                if store.deletedItems.isEmpty {
                    EmptyStateView(L("最近删除为空"), systemImage: "trash")
                        .listRowBackground(Color.clear)
                } else {
                    ForEach(store.deletedItems) { item in
                        HStack {
                            Button { previewItem = item } label: {
                                VaultGridCell(item: item).frame(width: 64, height: 64).clipped()
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(L("预览 %@", String(describing: item.title)))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.title).lineLimit(2)
                                Text(localizedCount(item.remainingTrashDays, one: "剩余 1 天", other: "剩余 %@ 天")).font(.caption).foregroundStyle(item.remainingTrashDays <= 3 ? Color.red : Color.secondary)
                                if let deletedAt = item.deletedAt {
                                    Text(L("删除于 %@", String(describing: deletedAt.formatted(date: .abbreviated, time: .shortened))))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Menu {
                                Button(L("恢复")) { perform { try store.restore(item) } }
                                Button(L("永久删除"), role: .destructive) {
                                    permanentDeleteID = item.id
                                }
                            } label: {
                                Label(L("更多操作"), systemImage: "ellipsis.circle")
                                    .labelStyle(.iconOnly)
                                    .frame(width: 44, height: 44).contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless)
                            .confirmationDialog(L("永久删除此项目？"), isPresented: $permanentDeleteID.presents(item.id),
                                                titleVisibility: .visible) {
                                Button(L("永久删除"), role: .destructive) {
                                    perform { try store.deletePermanently(item) }
                                }
                                Button(L("取消"), role: .cancel) {}
                            } message: { Text(L("此操作无法撤销。")) }
                        }
                    }
                }
            }
            .navigationTitle(L("最近删除"))
            .safeAreaInset(edge: .bottom) { VaultLockBar(onLock: onLock) }
            .sheet(item: $previewItem) { item in
                NavigationStack {
                    VaultDetailView(itemID: item.id, galleryIDs: store.deletedItems.map(\.id), onLock: onLock)
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("完成")) { previewItem = nil } } }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("完成")) { dismiss() }
                }
                if !store.deletedItems.isEmpty {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Menu {
                            Button(L("全部恢复")) { perform { try store.restoreAllTrash() } }
                            Button(L("全部删除"), role: .destructive) { confirmEmpty = true }
                        } label: {
                            Label(L("批量操作"), systemImage: "ellipsis.circle").labelStyle(.iconOnly)
                        }
                        .confirmationDialog(L("永久删除全部项目？"), isPresented: $confirmEmpty, titleVisibility: .visible) {
                            Button(L("永久删除"), role: .destructive) { perform { try store.emptyTrash() } }
                            Button(L("取消"), role: .cancel) {}
                        } message: { Text(L("此操作无法撤销。")) }
                    }
                }
            }
            .alert(L("操作失败"), isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button(L("好"), role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? L("未知错误"))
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
        // Keep the lock action outside every pushed screen's scrollable viewport.
        VStack(spacing: 0) {
            NavigationStack {
                Form {
                    Section {
                        HStack {
                            VStack(alignment: .leading, spacing: 10) {
                                Label(L("本机媒体占用"), systemImage: "square.stack.3d.up").font(.subheadline)
                                Text(ByteCountFormatter.string(fromByteCount: store.items.reduce(Int64(0)) { $0 + Int64($1.byteCount) }, countStyle: .file))
                                    .font(.largeTitle.bold()).lineLimit(1).minimumScaleFactor(0.6)
                                VaultCounts(items: store.activeItems)
                            }
                            Spacer()
                            Image(systemName: "checkmark.shield").font(.largeTitle).foregroundStyle(Sky.blue)
                        }.padding(.vertical, 14)
                    }.listRowBackground(Sky.blue.opacity(0.085))
                    Section(L("安全")) {
                        NavigationLink(L("修改口令")) { ChangePasscodeView() }
                        NavigationLink(L("面容 ID / 触控 ID")) { VaultBiometricSettings() }
                    }
                    Section(L("管理")) {
                        Button { originals = true } label: { Label(L("系统原件"), systemImage: "photo") }
                        Button { trash = true } label: { Label(localizedCount(store.deletedItems.count, one: "最近删除（1 项）", other: "最近删除（%@ 项）"), systemImage: "trash") }
                        NavigationLink(L("使用说明")) { VaultUsageHelp() }
                    }
                }
                .sheet(isPresented: $originals) { VaultOriginalsView(onLock: onLock) }
                .sheet(isPresented: $trash) { RecentlyDeletedView(onLock: onLock) }
                .navigationTitle(L("管理私人空间"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(L("完成")) { dismiss() }
                    }
                }
            }
            VaultLockBar(onLock: onLock)
        }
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
                SecureField(L("当前口令"), text: $current)
                    .keyboardType(.numberPad)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField(L("新口令"), text: $new)
                    .keyboardType(.numberPad)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField(L("再次输入新口令"), text: $confirmation)
                    .keyboardType(.numberPad)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField(L("新提示词（可选）"), text: $hint)
                if !new.isEmpty && !VaultAuthStore.isValidPasscode(new) {
                    validationLabel(L("新口令至少需要 4 位数字。"))
                } else if !confirmation.isEmpty && new != confirmation {
                    validationLabel(L("两次输入的新口令不一致。"))
                } else if !new.isEmpty
                            && !trimmedHint.isEmpty
                            && trimmedHint.localizedCaseInsensitiveContains(new) {
                    validationLabel(L("提示词不能包含完整口令。"))
                }
            }
            Button(L("修改口令")) { change() }
                .disabled(!canChange)
        }
        .navigationTitle(L("修改口令"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if hint.isEmpty { hint = authStore.hint }
        }
        .alert(L("修改口令"), isPresented: Binding(
            get: { message != nil },
            set: { if !$0 { message = nil } }
        )) {
            Button(L("好"), role: .cancel) { message = nil }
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
            message = L("口令已更新。私人媒体无需重新导入。")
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

private struct ScrollOffsetProbe: UIViewRepresentable {
    @Binding var offset: CGFloat

    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: .zero)
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        let coordinator = context.coordinator
        let binding = $offset
        DispatchQueue.main.async { [weak uiView] in
            guard let uiView else { return }
            coordinator.observeScrollView(above: uiView, offset: binding)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        private weak var scrollView: UIScrollView?
        private var observation: NSKeyValueObservation?

        func observeScrollView(above view: UIView, offset: Binding<CGFloat>) {
            var ancestor = view.superview
            while let current = ancestor, !(current is UIScrollView) {
                ancestor = current.superview
            }
            guard let scrollView = ancestor as? UIScrollView, self.scrollView !== scrollView else { return }
            self.scrollView = scrollView
            observation = scrollView.observe(\.contentOffset, options: [.initial, .new]) { scroll, _ in
                let value = max(0, scroll.contentOffset.y)
                DispatchQueue.main.async { offset.wrappedValue = value }
            }
        }
    }
}
