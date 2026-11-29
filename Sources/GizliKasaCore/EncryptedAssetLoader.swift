import AVFoundation

/// AVPlayer'a şifreli dosyayı, diske hiç düz veri yazmadan sunar.
///
/// Oynatıcı "gizlikasa://<uuid>.<uzantı>" adresini ister; AVFoundation bu şemayı
/// tanımadığı için istekleri bu temsilciye yönlendirir. Biz de istenen bayt
/// aralığına denk gelen 1 MiB'lık parçaları bellekte çözüp veririz.
/// Dış oynatıcı (QuickTime vb.) kullanılmadığı için onların geçmişine kayıt düşmez.
public final class EncryptedAssetLoader: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    public static let scheme = "gizlikasa"

    private let reader: EncryptedFileReader
    private let contentType: String
    private let delegateQueue = DispatchQueue(label: "gizlikasa.loader.delegate")
    private let workQueue = DispatchQueue(label: "gizlikasa.loader.work", qos: .userInitiated,
                                          attributes: .concurrent)
    private let maxResponse = 512 * 1024

    public let asset: AVURLAsset

    public init(reader: EncryptedFileReader, item: VaultItem) {
        self.reader = reader
        contentType = item.utType?.identifier ?? "public.mpeg-4"
        let ext = item.fileExtension.isEmpty ? "mp4" : item.fileExtension
        // URL'de dosya adı yok — yalnızca rastgele kimlik.
        let url = URL(string: "\(Self.scheme)://\(item.id.uuidString.lowercased()).\(ext)")!
        asset = AVURLAsset(url: url)
        super.init()
        asset.resourceLoader.setDelegate(self, queue: delegateQueue)
    }

    public func close() { reader.close() }

    public func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                        shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest) -> Bool {
        workQueue.async { [self] in handle(request) }
        return true
    }

    private func handle(_ request: AVAssetResourceLoadingRequest) {
        let total = Int64(reader.plainSize)
        if let info = request.contentInformationRequest {
            info.contentType = contentType
            info.contentLength = total
            info.isByteRangeAccessSupported = true
        }
        guard let data = request.dataRequest else { request.finishLoading(); return }
        do {
            var offset = data.currentOffset != 0 ? data.currentOffset : data.requestedOffset
            let end = data.requestsAllDataToEndOfResource
                ? total
                : min(total, data.requestedOffset + Int64(data.requestedLength))
            while offset < end {
                if request.isCancelled || request.isFinished { return }
                let len = Int(min(Int64(maxResponse), end - offset))
                let chunk = try reader.read(offset: UInt64(offset), length: len)
                if chunk.isEmpty { break }
                data.respond(with: chunk)
                offset += Int64(chunk.count)
            }
            if !request.isCancelled { request.finishLoading() }
        } catch {
            if !request.isCancelled { request.finishLoading(with: error) }
        }
    }
}
