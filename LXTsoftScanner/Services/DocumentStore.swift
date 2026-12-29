import Combine
import Foundation
import UIKit

enum DocumentStoreError: LocalizedError {
    case documentNotFound
    case pageNotFound
    case imageEncodingFailed
    case emptyDocument

    var errorDescription: String? {
        switch self {
        case .documentNotFound: return "找不到这份文档。"
        case .pageNotFound: return "找不到这一页。"
        case .imageEncodingFailed: return "图片处理失败，请重试。"
        case .emptyDocument: return "文档里还没有页面。"
        }
    }
}

enum ScanPageProcessingSource {
    /// VNDocumentCamera already supplies perspective-corrected, display-upright pages.
    case documentCamera
    /// Gallery/files need local rectangle detection and conservative orientation correction.
    case photoImport
    /// PDF pages and generated images are already rendered in their intended orientation.
    case rendered
}

@MainActor
final class DocumentStore: ObservableObject {
    @Published private(set) var documents: [ScanDocument] = []
    @Published private(set) var customFolders: [String] = ["我的文档"]

    private let fileManager: FileManager
    let rootURL: URL
    private let metadataURL: URL
    private let foldersURL: URL

    init(fileManager: FileManager = .default) {
        self.fileManager = fileManager
        let documentsDirectory = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        rootURL = documentsDirectory.appendingPathComponent("LXTsoft资料库", isDirectory: true)
        metadataURL = rootURL.appendingPathComponent("library.json")
        foldersURL = rootURL.appendingPathComponent("folders.json")
        try? fileManager.createDirectory(at: rootURL, withIntermediateDirectories: true)
        loadFolders()
        load()
    }

    var folders: [String] {
        Array(Set(customFolders + documents.map(\.folder) + ["我的文档"])).sorted()
    }

    var tags: [String] {
        Array(Set(documents.flatMap(\.tags))).sorted()
    }

    var recentDocuments: [ScanDocument] {
        documents.sorted { $0.updatedAt > $1.updatedAt }
    }

    func document(id: UUID) -> ScanDocument? {
        documents.first { $0.id == id }
    }

    func createDocument(
        title: String,
        mode: ScanMode,
        images: [UIImage],
        folder: String = "我的文档",
        tags: [String] = [],
        source: ScanPageProcessingSource = .rendered
    ) throws -> ScanDocument {
        guard !images.isEmpty else { throw DocumentStoreError.emptyDocument }
        let id = UUID()
        let directory = documentDirectory(id: id)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)

        do {
            let pages = try images.map { image in
                try saveNewPage(
                    image: image,
                    directory: directory,
                    filter: mode.recommendedFilter,
                    source: source
                )
            }
            let now = Date()
            let document = ScanDocument(
                id: id,
                title: normalizedTitle(title),
                pages: pages,
                tags: tags,
                folder: folder,
                scanMode: mode,
                createdAt: now,
                updatedAt: now
            )
            documents.insert(document, at: 0)
            try save()
            return document
        } catch {
            try? fileManager.removeItem(at: directory)
            throw error
        }
    }

    func addPages(
        documentID: UUID,
        images: [UIImage],
        filter: ScanFilter? = nil,
        source: ScanPageProcessingSource = .rendered
    ) throws {
        guard !images.isEmpty else { throw DocumentStoreError.emptyDocument }
        guard let index = documents.firstIndex(where: { $0.id == documentID }) else {
            throw DocumentStoreError.documentNotFound
        }
        let directory = documentDirectory(id: documentID)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let targetFilter = filter ?? documents[index].scanMode.recommendedFilter
        let newPages = try images.map { image in
            try saveNewPage(
                image: image,
                directory: directory,
                filter: targetFilter,
                source: source
            )
        }
        documents[index].pages.append(contentsOf: newPages)
        documents[index].updatedAt = Date()
        try save()
    }

    func addPages(documentID: UUID, pageImages: [UIImage], at insertionIndex: Int?) throws {
        guard !pageImages.isEmpty else { throw DocumentStoreError.emptyDocument }
        guard let index = documents.firstIndex(where: { $0.id == documentID }) else {
            throw DocumentStoreError.documentNotFound
        }
        let directory = documentDirectory(id: documentID)
        let pages = try pageImages.map {
            try saveNewPage(
                image: $0,
                directory: directory,
                filter: documents[index].scanMode.recommendedFilter,
                source: .rendered
            )
        }
        let insertion = min(max(insertionIndex ?? documents[index].pages.count, 0), documents[index].pages.count)
        documents[index].pages.insert(contentsOf: pages, at: insertion)
        documents[index].updatedAt = Date()
        try save()
    }

    func refreshAllThumbnails(documentID: UUID) {
        guard let document = document(id: documentID) else { return }
        for page in document.pages {
            refreshThumbnail(documentID: documentID, page: page)
        }
    }

    private func refreshThumbnail(documentID: UUID, page: ScanPage) {
        guard let original = loadOriginal(documentID: documentID, page: page) else { return }
        let thumbnail = ImageProcessingService.render(
            page: page,
            original: original,
            maxDimension: 720,
            includeAnnotations: true
        )
        if let data = thumbnail.jpegData(compressionQuality: 0.82) {
            try? data.write(to: thumbnailURL(documentID: documentID, page: page), options: .atomic)
        }
    }

    func updatePage(documentID: UUID, page: ScanPage) {
        guard
            let documentIndex = documents.firstIndex(where: { $0.id == documentID }),
            let pageIndex = documents[documentIndex].pages.firstIndex(where: { $0.id == page.id })
        else { return }
        documents[documentIndex].pages[pageIndex] = page
        documents[documentIndex].updatedAt = Date()
        refreshThumbnail(documentID: documentID, page: page)
        try? save()
    }

    func updateDocument(_ document: ScanDocument) {
        guard let index = documents.firstIndex(where: { $0.id == document.id }) else { return }
        var updated = document
        updated.updatedAt = Date()
        documents[index] = updated
        try? save()
    }

    func rename(documentID: UUID, title: String) {
        guard let index = documents.firstIndex(where: { $0.id == documentID }) else { return }
        documents[index].title = normalizedTitle(title)
        documents[index].updatedAt = Date()
        try? save()
    }

    func toggleFavorite(documentID: UUID) {
        guard let index = documents.firstIndex(where: { $0.id == documentID }) else { return }
        documents[index].isFavorite.toggle()
        documents[index].updatedAt = Date()
        try? save()
    }

    func toggleLock(documentID: UUID) {
        guard let index = documents.firstIndex(where: { $0.id == documentID }) else { return }
        documents[index].isLocked.toggle()
        documents[index].updatedAt = Date()
        try? save()
    }

    func setTags(_ tags: [String], documentID: UUID) {
        guard let index = documents.firstIndex(where: { $0.id == documentID }) else { return }
        documents[index].tags = Array(Set(tags.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty })).sorted()
        documents[index].updatedAt = Date()
        try? save()
    }


    @discardableResult
    func createFolder(_ value: String) -> Bool {
        let name = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !folders.contains(name) else { return false }
        customFolders.append(name)
        customFolders.sort()
        saveFolders()
        return true
    }

    func deleteFolder(_ folder: String) {
        guard folder != "我的文档" else { return }
        for index in documents.indices where documents[index].folder == folder {
            documents[index].folder = "我的文档"
            documents[index].updatedAt = Date()
        }
        customFolders.removeAll { $0 == folder }
        saveFolders()
        try? save()
    }

    func renameFolder(_ folder: String, to value: String) {
        let newName = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard folder != "我的文档", !newName.isEmpty, !folders.contains(newName) else { return }
        for index in documents.indices where documents[index].folder == folder {
            documents[index].folder = newName
            documents[index].updatedAt = Date()
        }
        if let index = customFolders.firstIndex(of: folder) {
            customFolders[index] = newName
        } else {
            customFolders.append(newName)
        }
        customFolders = Array(Set(customFolders + ["我的文档"])).sorted()
        saveFolders()
        try? save()
    }

    func move(documentID: UUID, to folder: String) {
        guard let index = documents.firstIndex(where: { $0.id == documentID }) else { return }
        documents[index].folder = folder.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "我的文档" : folder
        documents[index].updatedAt = Date()
        try? save()
    }

    func deletePage(documentID: UUID, pageID: UUID) {
        guard
            let documentIndex = documents.firstIndex(where: { $0.id == documentID }),
            let pageIndex = documents[documentIndex].pages.firstIndex(where: { $0.id == pageID })
        else { return }
        let page = documents[documentIndex].pages.remove(at: pageIndex)
        try? fileManager.removeItem(at: imageURL(documentID: documentID, page: page))
        try? fileManager.removeItem(at: thumbnailURL(documentID: documentID, page: page))
        documents[documentIndex].updatedAt = Date()
        try? save()
    }

    func movePages(documentID: UUID, from source: IndexSet, to destination: Int) {
        guard let index = documents.firstIndex(where: { $0.id == documentID }) else { return }
        var pages = documents[index].pages
        let moving = source.sorted().compactMap { $0 < pages.count ? pages[$0] : nil }
        let removedBeforeDestination = source.filter { $0 < destination }.count
        for offset in source.sorted(by: >) where offset < pages.count {
            pages.remove(at: offset)
        }
        let insertion = min(max(destination - removedBeforeDestination, 0), pages.count)
        pages.insert(contentsOf: moving, at: insertion)
        documents[index].pages = pages
        documents[index].updatedAt = Date()
        try? save()
    }

    func duplicatePage(documentID: UUID, pageID: UUID) throws {
        guard
            let documentIndex = documents.firstIndex(where: { $0.id == documentID }),
            let originalPage = documents[documentIndex].pages.first(where: { $0.id == pageID }),
            let image = loadOriginal(documentID: documentID, page: originalPage)
        else { throw DocumentStoreError.pageNotFound }

        var copy = try saveNewPage(
            image: image,
            directory: documentDirectory(id: documentID),
            filter: originalPage.filter,
            source: .rendered
        )
        copy.cropQuad = originalPage.cropQuad
        copy.rotationQuarterTurns = originalPage.rotationQuarterTurns
        copy.flipVertical = originalPage.flipVertical
        copy.annotations = originalPage.annotations
        copy.ocrText = originalPage.ocrText
        if let pageIndex = documents[documentIndex].pages.firstIndex(where: { $0.id == pageID }) {
            documents[documentIndex].pages.insert(copy, at: pageIndex + 1)
            documents[documentIndex].updatedAt = Date()
            try save()
        }
    }

    func duplicateDocument(documentID: UUID) throws {
        guard let source = document(id: documentID) else { throw DocumentStoreError.documentNotFound }
        let images: [UIImage] = try source.pages.map { page in
            guard let image = loadOriginal(documentID: documentID, page: page) else {
                throw DocumentStoreError.pageNotFound
            }
            return image
        }
        var copy = try createDocument(
            title: source.title + " 副本",
            mode: source.scanMode,
            images: images,
            folder: source.folder,
            tags: source.tags
        )
        for index in copy.pages.indices where index < source.pages.count {
            let originalPage = source.pages[index]
            copy.pages[index].filter = originalPage.filter
            copy.pages[index].rotationQuarterTurns = originalPage.rotationQuarterTurns
            copy.pages[index].flipVertical = originalPage.flipVertical
            copy.pages[index].cropQuad = originalPage.cropQuad
            copy.pages[index].ocrText = originalPage.ocrText
            copy.pages[index].annotations = originalPage.annotations
        }
        copy.watermark = source.watermark
        copy.isFavorite = source.isFavorite
        copy.isLocked = source.isLocked
        updateDocument(copy)
        refreshAllThumbnails(documentID: copy.id)
    }

    func deleteDocument(documentID: UUID) {
        documents.removeAll { $0.id == documentID }
        try? fileManager.removeItem(at: documentDirectory(id: documentID))
        try? save()
    }

    func mergeDocuments(_ ids: [UUID], title: String) throws -> ScanDocument {
        let selected = ids.compactMap { document(id: $0) }
        guard !selected.isEmpty else { throw DocumentStoreError.documentNotFound }
        var sourcePages: [(page: ScanPage, image: UIImage)] = []
        for document in selected {
            for page in document.pages {
                guard let image = loadOriginal(documentID: document.id, page: page) else {
                    throw DocumentStoreError.pageNotFound
                }
                sourcePages.append((page, image))
            }
        }
        guard !sourcePages.isEmpty else { throw DocumentStoreError.emptyDocument }
        var merged = try createDocument(
            title: title,
            mode: .document,
            images: sourcePages.map { $0.image }
        )
        for index in merged.pages.indices where index < sourcePages.count {
            let source = sourcePages[index].page
            merged.pages[index].filter = source.filter
            merged.pages[index].rotationQuarterTurns = source.rotationQuarterTurns
            merged.pages[index].flipVertical = source.flipVertical
            merged.pages[index].cropQuad = source.cropQuad
            merged.pages[index].ocrText = source.ocrText
            merged.pages[index].annotations = source.annotations
        }
        merged.watermark = selected[0].watermark
        merged.updatedAt = Date()
        if let index = documents.firstIndex(where: { $0.id == merged.id }) {
            documents[index] = merged
            try save()
        }
        refreshAllThumbnails(documentID: merged.id)
        return merged
    }

    func imageURL(documentID: UUID, page: ScanPage) -> URL {
        documentDirectory(id: documentID).appendingPathComponent(page.imageFileName)
    }

    func thumbnailURL(documentID: UUID, page: ScanPage) -> URL {
        let base = (page.imageFileName as NSString).deletingPathExtension
        return documentDirectory(id: documentID).appendingPathComponent(base + "-thumb.jpg")
    }

    func loadOriginal(documentID: UUID, page: ScanPage) -> UIImage? {
        UIImage(contentsOfFile: imageURL(documentID: documentID, page: page).path)
    }

    func loadImage(
        documentID: UUID,
        page: ScanPage,
        maxDimension: CGFloat = 2400,
        includeAnnotations: Bool = true,
        includeWatermark: Bool = false
    ) -> UIImage? {
        guard let original = loadOriginal(documentID: documentID, page: page) else { return nil }
        let watermark = includeWatermark ? document(id: documentID)?.watermark : nil
        return ImageProcessingService.render(
            page: page,
            original: original,
            maxDimension: maxDimension,
            includeAnnotations: includeAnnotations,
            watermark: watermark
        )
    }

    func loadThumbnail(documentID: UUID, page: ScanPage) -> UIImage? {
        if let thumbnail = UIImage(contentsOfFile: thumbnailURL(documentID: documentID, page: page).path) {
            return thumbnail
        }
        return loadImage(documentID: documentID, page: page, maxDimension: 720)
    }

    func exportDocumentPDF(documentID: UUID) throws -> URL {
        guard let document = document(id: documentID) else { throw DocumentStoreError.documentNotFound }
        let pages: [(page: ScanPage, image: UIImage)] = document.pages.compactMap { page in
            guard let image = loadOriginal(documentID: documentID, page: page) else { return nil }
            return (page, image)
        }
        guard !pages.isEmpty else { throw DocumentStoreError.emptyDocument }
        let paperRaw = UserDefaults.standard.string(forKey: AppPreferenceKey.defaultPaper) ?? PDFPaperSize.a4.rawValue
        let options = PDFExportOptions(
            paperSize: PDFPaperSize(rawValue: paperRaw) ?? .a4,
            includeWatermark: true,
            jpegQuality: CGFloat(UserDefaults.standard.double(forKey: AppPreferenceKey.imageQuality).nonZero ?? 0.90)
        )
        return try PDFService.makePDF(
            title: document.title,
            pages: pages,
            watermark: document.watermark,
            options: options
        )
    }

    func exportDocumentLongImage(documentID: UUID) throws -> URL {
        guard let document = document(id: documentID) else { throw DocumentStoreError.documentNotFound }
        let pages: [(page: ScanPage, image: UIImage)] = document.pages.compactMap { page in
            guard let image = loadOriginal(documentID: documentID, page: page) else { return nil }
            return (page, image)
        }
        return try PDFService.makeLongImage(pages: pages)
    }

    func exportPage(documentID: UUID, pageID: UUID) throws -> URL {
        guard
            let document = document(id: documentID),
            let page = document.pages.first(where: { $0.id == pageID }),
            let image = loadOriginal(documentID: documentID, page: page)
        else { throw DocumentStoreError.pageNotFound }
        let rendered = ImageProcessingService.render(
            page: page,
            original: image,
            maxDimension: 4032,
            includeAnnotations: true,
            watermark: document.watermark
        )
        guard let data = rendered.jpegData(compressionQuality: 0.92) else {
            throw DocumentStoreError.imageEncodingFailed
        }
        let url = PDFService.exportsDirectory().appendingPathComponent("\(PDFService.sanitizedFileName(document.title))-\(page.id.uuidString.prefix(6)).jpg")
        try data.write(to: url, options: .atomic)
        return url
    }

    func exportAllPages(documentID: UUID) throws -> [URL] {
        guard let document = document(id: documentID) else { throw DocumentStoreError.documentNotFound }
        return try document.pages.map { page in
            guard let image = loadOriginal(documentID: documentID, page: page) else {
                throw DocumentStoreError.pageNotFound
            }
            let rendered = ImageProcessingService.render(
                page: page,
                original: image,
                maxDimension: 4032,
                includeAnnotations: true,
                watermark: document.watermark
            )
            guard let data = rendered.jpegData(compressionQuality: 0.92) else {
                throw DocumentStoreError.imageEncodingFailed
            }
            let name = "\(PDFService.sanitizedFileName(document.title))-\(String(format: "%03d", (document.pages.firstIndex(of: page) ?? 0) + 1)).jpg"
            let url = PDFService.exportsDirectory().appendingPathComponent(name)
            try data.write(to: url, options: .atomic)
            return url
        }
    }

    func storageBytes() -> Int64 {
        guard let enumerator = fileManager.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }

        var total: Int64 = 0
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: [.fileSizeKey])
            total += Int64(values?.fileSize ?? 0)
        }
        return total
    }

    func clearExportCache() {
        try? fileManager.removeItem(at: PDFService.exportsDirectory())
        try? fileManager.createDirectory(at: PDFService.exportsDirectory(), withIntermediateDirectories: true)
    }

    private func saveNewPage(
        image: UIImage,
        directory: URL,
        filter: ScanFilter,
        source: ScanPageProcessingSource
    ) throws -> ScanPage {
        let id = UUID()
        let fileName = id.uuidString + ".jpg"
        let normalized = ImageProcessingService.normalized(image)
        var page = ScanPage(id: id, imageFileName: fileName, filter: filter)

        if source != .rendered {
            let purpose: AutoCropPurpose = source == .documentCamera ? .documentCamera : .importedPhoto
            page.cropQuad = AutoCropService.autoCropQuad(in: normalized, purpose: purpose) ?? .full

            // Detect text orientation only after perspective correction. The
            // eight-way search also detects vertically mirrored pages, which a
            // rotation-only classifier cannot repair. Pure 180-degree guesses
            // stay disabled because handwriting and tables make upside-down OCR
            // scores deceptively strong.
            let geometryPage = ScanPage(
                imageFileName: "geometry-preview",
                filter: .original,
                cropQuad: page.cropQuad
            )
            let correctedPreview = ImageProcessingService.render(
                page: geometryPage,
                original: normalized,
                maxDimension: 1800,
                includeAnnotations: false
            )
            let orientation = AutoCropService.recommendedPageOrientation(for: correctedPreview)
            page.rotationQuarterTurns = orientation.rotationQuarterTurns
            page.flipVertical = orientation.flipVertical
        }
        guard let data = normalized.jpegData(compressionQuality: 0.95) else {
            throw DocumentStoreError.imageEncodingFailed
        }
        try data.write(to: directory.appendingPathComponent(fileName), options: .atomic)
        let thumbnail = ImageProcessingService.render(
            page: page,
            original: normalized,
            maxDimension: 720,
            includeAnnotations: true
        )
        if let thumbData = thumbnail.jpegData(compressionQuality: 0.82) {
            let base = (fileName as NSString).deletingPathExtension
            try? thumbData.write(to: directory.appendingPathComponent(base + "-thumb.jpg"), options: .atomic)
        }
        return page
    }

    private func documentDirectory(id: UUID) -> URL {
        rootURL.appendingPathComponent(id.uuidString, isDirectory: true)
    }


    private func loadFolders() {
        guard let data = try? Data(contentsOf: foldersURL),
              let decoded = try? JSONDecoder().decode([String].self, from: data)
        else { return }
        customFolders = Array(Set(decoded + ["我的文档"])).sorted()
    }

    private func saveFolders() {
        if let data = try? JSONEncoder().encode(customFolders) {
            try? data.write(to: foldersURL, options: .atomic)
        }
    }

    private func load() {
        guard
            let data = try? Data(contentsOf: metadataURL),
            let decoded = try? JSONDecoder().decode([ScanDocument].self, from: data)
        else { return }
        documents = decoded.sorted { $0.updatedAt > $1.updatedAt }
    }

    private func save() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(documents)
        try data.write(to: metadataURL, options: .atomic)
    }

    private func normalizedTitle(_ value: String) -> String {
        let title = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? "扫描文档 \(Date().chineseShortString)" : title
    }
}

private extension Double {
    var nonZero: Double? {
        self == 0 ? nil : self
    }
}
