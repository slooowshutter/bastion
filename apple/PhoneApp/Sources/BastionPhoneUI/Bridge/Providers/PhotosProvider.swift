import BastionKit
import CoreLocation
import Foundation
import ImageIO
import Photos
import UniformTypeIdentifiers
import Vision

#if os(iOS)
import UIKit
#endif

// Part 26 (CONTRACTS-26.md): Photos provider backed by PhotoKit + Vision
// (on-device OCR and scene classification). Returns compressed JPEG bytes on
// `get_photo` so Mac agents can visually inspect matched photos.

public final class PhotosProvider: PhoneSourceProvider, Sendable {
    public let source: PhoneSource = .photos

    public init() {}

    public func permissionState() async -> PhonePermissionState {
        mapPhotoAuth(PHPhotoLibrary.authorizationStatus(for: .readWrite))
    }

    public func requestPermission() async -> PhonePermissionState {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        return mapPhotoAuth(status)
    }

    public func handle(action: String, params: [String: BridgeJSON]) async -> PhoneQueryOutput {
        guard await permissionState() == .allowed else {
            return .failure("Photos access is not granted on this iPhone.")
        }
        switch action {
        case "list_albums":
            return listAlbums()
        case "search":
            return await searchPhotos(params)
        case "get_photo":
            return await getPhoto(params)
        case "favorite":
            return await setFavorite(params)
        case "create_album":
            return await createAlbum(params)
        default:
            return .failure("Unknown photos action '\(action)'. Valid: \(source.actions.joined(separator: ", ")).")
        }
    }

    private func listAlbums() -> PhoneQueryOutput {
        var albums: [BridgeJSON] = []
        let smartSubtypes: [(PHAssetCollectionSubtype, String)] = [
            (.smartAlbumFavorites, "Favorites"),
            (.smartAlbumScreenshots, "Screenshots"),
            (.smartAlbumVideos, "Videos"),
            (.smartAlbumSelfPortraits, "Selfies"),
            (.smartAlbumPanoramas, "Panoramas"),
            (.smartAlbumLivePhotos, "Live Photos"),
            (.smartAlbumDepthEffect, "Portraits"),
        ]
        for (subtype, fallbackName) in smartSubtypes {
            let result = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: subtype, options: nil)
            result.enumerateObjects { col, _, _ in
                let count = PHAsset.fetchAssets(in: col, options: nil).count
                albums.append(.object([
                    "id": .string(col.localIdentifier),
                    "title": .string(col.localizedTitle ?? fallbackName),
                    "kind": .string("smart"),
                    "count": .int(count),
                ]))
            }
        }
        let userAlbums = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil)
        userAlbums.enumerateObjects { col, _, _ in
            let count = PHAsset.fetchAssets(in: col, options: nil).count
            albums.append(.object([
                "id": .string(col.localIdentifier),
                "title": .string(col.localizedTitle ?? "Untitled"),
                "kind": .string("user"),
                "count": .int(count),
            ]))
        }
        return .success(.object(["albums": .array(albums), "count": .int(albums.count)]))
    }

    private func searchPhotos(_ params: [String: BridgeJSON]) async -> PhoneQueryOutput {
        let fromDate = BridgeDates.parse(params["from"]?.stringValue)
        let toDate = BridgeDates.parse(params["to"]?.stringValue)
        let nearLat = params["near_lat"]?.doubleValue
        let nearLon = params["near_lon"]?.doubleValue
        let radiusMeters = max(50, params["radius_m"]?.doubleValue ?? 2_000)
        let albumName = params["album"]?.stringValue?.lowercased()
        let screenshotsOnly = params["screenshots_only"]?.boolValue ?? false
        let favoritesOnly = params["favorites_only"]?.boolValue ?? false
        let mediaTypeStr = params["media_type"]?.stringValue?.lowercased()
        let textQuery = params["text_query"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let limit = max(1, min(params["limit"]?.intValue ?? 30, 100))

        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]

        var predicates: [NSPredicate] = []
        if let fromDate {
            predicates.append(NSPredicate(format: "creationDate >= %@", fromDate as NSDate))
        }
        if let toDate {
            predicates.append(NSPredicate(format: "creationDate <= %@", toDate as NSDate))
        }
        if favoritesOnly {
            predicates.append(NSPredicate(format: "isFavorite == YES"))
        }
        if screenshotsOnly {
            predicates.append(NSPredicate(format: "(mediaSubtypes & %d) != 0", PHAssetMediaSubtype.photoScreenshot.rawValue))
        }
        if mediaTypeStr == "image" || mediaTypeStr == "photo" {
            predicates.append(NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue))
        } else if mediaTypeStr == "video" {
            predicates.append(NSPredicate(format: "mediaType == %d", PHAssetMediaType.video.rawValue))
        }
        if !predicates.isEmpty {
            options.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)
        }

        let fetchResult: PHFetchResult<PHAsset>
        if let albumName, !albumName.isEmpty {
            guard let collection = findAlbum(named: albumName) else {
                return .failure("No photo album matching '\(albumName)'.")
            }
            fetchResult = PHAsset.fetchAssets(in: collection, options: options)
        } else {
            fetchResult = PHAsset.fetchAssets(with: options)
        }

        let nearLocation: CLLocation? = if let nearLat, let nearLon {
            CLLocation(latitude: nearLat, longitude: nearLon)
        } else {
            nil
        }

        // Collect metadata-matching assets first. When `text_query` is given,
        // cap OCR candidates to 40 most recent matches so searches stay fast.
        let candidateCap = (textQuery?.isEmpty == false) ? max(limit * 3, 40) : limit
        var candidates: [PHAsset] = []
        fetchResult.enumerateObjects { asset, _, stop in
            if let nearLocation {
                guard let loc = asset.location, loc.distance(from: nearLocation) <= radiusMeters else { return }
            }
            candidates.append(asset)
            if candidates.count >= candidateCap {
                stop.pointee = true
            }
        }

        var items: [BridgeJSON] = []
        for asset in candidates {
            var ocrText: String? = nil
            if let textQuery, !textQuery.isEmpty {
                if let cgImage = await loadCGImage(for: asset, maxDimension: 900) {
                    let recognized = recognizeText(in: cgImage)
                    if !recognized.lowercased().contains(textQuery) {
                        continue
                    }
                    ocrText = recognized
                } else {
                    continue
                }
            }
            items.append(encodeAsset(asset, ocrText: ocrText, labels: nil))
            if items.count >= limit { break }
        }
        return .success(.object([
            "photos": .array(items),
            "count": .int(items.count),
            "scanned": .int(candidates.count),
        ]))
    }

    private func getPhoto(_ params: [String: BridgeJSON]) async -> PhoneQueryOutput {
        guard let id = params["id"]?.stringValue, !id.isEmpty else {
            return .failure("id is required.")
        }
        let fetched = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil)
        guard let asset = fetched.firstObject else {
            return .failure("No photo found with id '\(id)'.")
        }
        let maxDim = max(256, min(params["max_dimension"]?.intValue ?? 1024, 1600))
        let runOCR = params["ocr"]?.boolValue ?? true
        let runClassify = params["classify"]?.boolValue ?? false

        guard let cgImage = await loadCGImage(for: asset, maxDimension: maxDim) else {
            return .failure("Could not load image data for photo '\(id)'.")
        }
        let jpeg = encodeJPEG(cgImage, maxBytes: Limits.phoneImageMaxBytes)
        let ocrText = runOCR ? recognizeText(in: cgImage) : nil
        let labels = runClassify ? classifyImage(cgImage) : nil
        let payload = BridgeJSON.object([
            "photo": encodeAsset(asset, ocrText: ocrText, labels: labels),
            "image_bytes": .int(jpeg.count),
        ])
        return .success(payload, imageJPEG: jpeg)
    }

    private func setFavorite(_ params: [String: BridgeJSON]) async -> PhoneQueryOutput {
        guard let id = params["id"]?.stringValue, !id.isEmpty else {
            return .failure("id is required.")
        }
        let favorite = params["favorite"]?.boolValue ?? true
        let fetched = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil)
        guard let asset = fetched.firstObject else {
            return .failure("No photo found with id '\(id)'.")
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetChangeRequest(for: asset)
                request.isFavorite = favorite
            }
            return .success(.object(["id": .string(id), "favorite": .bool(favorite)]))
        } catch {
            return .failure("Failed to update favorite: \(error.localizedDescription)")
        }
    }

    private func createAlbum(_ params: [String: BridgeJSON]) async -> PhoneQueryOutput {
        guard let title = params["title"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else {
            return .failure("title is required.")
        }
        let assetIDs = params["asset_ids"]?.stringArray ?? []
        var createdID = ""
        var addedCount = 0
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let req = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title)
                createdID = req.placeholderForCreatedAssetCollection.localIdentifier
                if !assetIDs.isEmpty {
                    let assets = PHAsset.fetchAssets(withLocalIdentifiers: assetIDs, options: nil)
                    req.addAssets(assets)
                    addedCount = assets.count
                }
            }
            return .success(.object(["id": .string(createdID), "title": .string(title), "added": .int(addedCount)]))
        } catch {
            return .failure("Failed to create album: \(error.localizedDescription)")
        }
    }

    private func findAlbum(named lower: String) -> PHAssetCollection? {
        for type: PHAssetCollectionType in [.album, .smartAlbum] {
            let result = PHAssetCollection.fetchAssetCollections(with: type, subtype: .any, options: nil)
            var found: PHAssetCollection?
            result.enumerateObjects { col, _, stop in
                if col.localizedTitle?.lowercased() == lower || col.localIdentifier.lowercased() == lower {
                    found = col
                    stop.pointee = true
                }
            }
            if let found { return found }
        }
        return nil
    }

    private func encodeAsset(_ asset: PHAsset, ocrText: String?, labels: [String]?) -> BridgeJSON {
        var obj: [String: BridgeJSON] = [
            "id": .string(asset.localIdentifier),
            "media_type": .string(asset.mediaType == .video ? "video" : "image"),
            "width": .int(asset.pixelWidth),
            "height": .int(asset.pixelHeight),
            "favorite": .bool(asset.isFavorite),
            "screenshot": .bool(asset.mediaSubtypes.contains(.photoScreenshot)),
        ]
        if let created = asset.creationDate {
            obj["created_at"] = .string(BridgeDates.format(created))
        }
        if asset.mediaType == .video {
            obj["duration_s"] = .double(asset.duration)
        }
        if let loc = asset.location {
            obj["lat"] = .double(loc.coordinate.latitude)
            obj["lon"] = .double(loc.coordinate.longitude)
        }
        if let ocrText, !ocrText.isEmpty {
            obj["ocr_text"] = .string(ocrText)
        }
        if let labels, !labels.isEmpty {
            obj["labels"] = .array(labels.map { .string($0) })
        }
        return .object(obj)
    }

    private func loadCGImage(for asset: PHAsset, maxDimension: Int) async -> CGImage? {
        let size = CGSize(width: maxDimension, height: maxDimension)
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        options.isSynchronous = false
        return await withCheckedContinuation { continuation in
            let resumed = ResumeOnce()
            PHImageManager.default().requestImage(for: asset, targetSize: size, contentMode: .aspectFit, options: options) { image, info in
                let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                if degraded { return }
                guard resumed.claim() else { return }
                #if os(iOS)
                continuation.resume(returning: image?.cgImage)
                #else
                if let image {
                    var rect = CGRect(origin: .zero, size: image.size)
                    continuation.resume(returning: image.cgImage(forProposedRect: &rect, context: nil, hints: nil))
                } else {
                    continuation.resume(returning: nil)
                }
                #endif
            }
        }
    }

    private func encodeJPEG(_ cgImage: CGImage, maxBytes: Int) -> Data {
        for quality in [0.78, 0.60, 0.42, 0.25] {
            let data = NSMutableData()
            guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
                return Data()
            }
            let props: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
            CGImageDestinationAddImage(dest, cgImage, props as CFDictionary)
            if CGImageDestinationFinalize(dest), data.length <= maxBytes {
                return data as Data
            }
        }
        return Data()
    }

    private func recognizeText(in cgImage: CGImage) -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast
        request.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        guard (try? handler.perform([request])) != nil,
            let observations = request.results
        else {
            return ""
        }
        return observations
            .compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: "\n")
    }

    private func classifyImage(_ cgImage: CGImage) -> [String] {
        let request = VNClassifyImageRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        guard (try? handler.perform([request])) != nil,
            let observations = request.results
        else {
            return []
        }
        return observations
            .filter { $0.confidence >= 0.25 }
            .prefix(10)
            .map(\.identifier)
    }
}

private final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}

private func mapPhotoAuth(_ status: PHAuthorizationStatus) -> PhonePermissionState {
    switch status {
    case .authorized, .limited: .allowed
    case .notDetermined: .notAsked
    case .denied: .denied
    case .restricted: .restricted
    @unknown default: .denied
    }
}
