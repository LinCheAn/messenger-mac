import Foundation
import UserNotifications

final class Avatar: NSObject, URLSessionTaskDelegate {
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 1.5
        return URLSession(configuration: config, delegate: Avatar(), delegateQueue: nil)
    }()

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    static func imageData(_ url: URL) async -> Data? {
        guard Policy.avatar(url),
              let (tmp, response) = try? await session.download(from: url) else { return nil }
        defer { try? FileManager.default.removeItem(at: tmp) }
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              ["image/png", "image/jpeg", "image/webp", "image/avif"].contains(response.mimeType ?? ""),
              let size = try? tmp.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 2_000_000
        else { return nil }
        return try? Data(contentsOf: tmp)
    }

    static func fetch(_ url: URL) async -> UNNotificationAttachment? {
        guard Policy.avatar(url),
              let (tmp, response) = try? await session.download(from: url) else { return nil }
        defer { try? FileManager.default.removeItem(at: tmp) }
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let mime = response.mimeType, let ext = ["image/png": "png", "image/jpeg": "jpg"][mime],
              let size = try? tmp.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 2_000_000
        else { return nil }
        let dest = tmp.appendingPathExtension(ext)
        do {
            try FileManager.default.moveItem(at: tmp, to: dest)
            return try UNNotificationAttachment(identifier: "avatar", url: dest)
        } catch {
            try? FileManager.default.removeItem(at: dest)
            return nil
        }
    }
}
