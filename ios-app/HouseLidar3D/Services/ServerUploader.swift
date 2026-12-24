import Foundation

enum UploadError: LocalizedError {
    case invalidURL
    case badResponse(Int, String)
    case missingFiles

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Endereco do servidor invalido. Use algo como http://192.168.1.10:3000"
        case .badResponse(let code, let body):
            return "Erro HTTP \(code): \(body)"
        case .missingFiles:
            return "Arquivos do escaneamento nao encontrados no iPhone."
        }
    }
}

struct ServerUploader {
    static func normalizedBaseURL(_ raw: String) -> URL? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return nil }
        if !trimmed.hasPrefix("http://") && !trimmed.hasPrefix("https://") {
            trimmed = "http://" + trimmed
        }
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        return URL(string: trimmed)
    }

    static func checkHealth(serverURLString: String) async throws -> String {
        guard let base = normalizedBaseURL(serverURLString),
              let url = URL(string: "\(base.absoluteString)/api/health") else {
            throw UploadError.invalidURL
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 5
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw UploadError.badResponse(0, "Resposta invalida")
        }
        guard (200...299).contains(http.statusCode) else {
            let text = String(data: data, encoding: .utf8) ?? ""
            throw UploadError.badResponse(http.statusCode, text)
        }
        return "Conectado ao PC!"
    }

    static func upload(scan: SavedScan, jsonURL: URL, usdzURL: URL, serverURLString: String) async throws {
        guard let base = normalizedBaseURL(serverURLString),
              let url = URL(string: "\(base.absoluteString)/api/scans") else {
            throw UploadError.invalidURL
        }

        guard let jsonData = try? Data(contentsOf: jsonURL),
              let usdzData = try? Data(contentsOf: usdzURL) else {
            throw UploadError.missingFiles
        }

        // Send JSON blueprint + base64 USDZ in a single clean JSON payload (no multipart edge cases)
        let payload: [String: Any] = [
            "id": scan.id,
            "name": scan.name,
            "blueprintJson": String(data: jsonData, encoding: .utf8) ?? "{}",
            "usdzBase64": usdzData.base64EncodedString()
        ]

        let bodyData = try JSONSerialization.data(withJSONObject: payload)

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 60
        request.httpBody = bodyData

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw UploadError.badResponse(0, "Resposta invalida")
        }
        guard (200...299).contains(http.statusCode) else {
            let text = String(data: data, encoding: .utf8) ?? ""
            throw UploadError.badResponse(http.statusCode, text)
        }
    }
}
