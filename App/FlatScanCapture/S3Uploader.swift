// Uploads a file to an S3 bucket with one PUT, signed here with AWS Signature
// Version 4. No AWS SDK. The signing is a pure function, so that it can be
// checked against a reference with a fixed date; this file also compiles on
// Linux for that reason.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

// MARK: Signature Version 4

enum SigV4 {
    /// The value of x-amz-content-sha256 for a body that is not hashed. S3
    /// accepts it over HTTPS.
    static let unsignedPayload = "UNSIGNED-PAYLOAD"

    /// The Authorization header for a request.
    ///
    /// `path` is the plain path ("/captures/a b.zip"); it is encoded here, and
    /// the request must be sent to `encodePath(path)`. `headers` are the
    /// headers to sign besides host and x-amz-date, which are always signed;
    /// the request must carry x-amz-date set to `timestamp(date)`. The payload
    /// hash is the x-amz-content-sha256 header, or UNSIGNED-PAYLOAD without one.
    static func authorizationHeader(method: String,
                                    host: String,
                                    path: String,
                                    query: [String: String],
                                    headers: [String: String],
                                    region: String,
                                    service: String = "s3",
                                    accessKeyId: String,
                                    secretKey: String,
                                    date: Date) -> String {
        let amzDate = timestamp(date)
        let day = String(amzDate.prefix(8))

        var signed: [String: String] = [:]
        for (name, value) in headers {
            signed[name.lowercased()] = value
                .split(whereSeparator: { $0 == " " || $0 == "\t" })
                .joined(separator: " ")
        }
        signed["host"] = host
        signed["x-amz-date"] = amzDate
        let names = signed.keys.sorted()
        let canonicalHeaders = names.map { "\($0):\(signed[$0] ?? "")\n" }.joined()
        let signedHeaders = names.joined(separator: ";")
        let payloadHash = signed["x-amz-content-sha256"] ?? unsignedPayload

        // Encoded "name=value" pairs in order. "=" sorts before every
        // character a name can hold, so shorter names come first, as required.
        var pairs: [String] = []
        for (name, value) in query {
            pairs.append(uriEncode(name) + "=" + uriEncode(value))
        }
        let canonicalQuery = pairs.sorted().joined(separator: "&")

        let canonicalRequest = [method.uppercased(),
                                encodePath(path),
                                canonicalQuery,
                                canonicalHeaders,
                                signedHeaders,
                                payloadHash].joined(separator: "\n")

        let scope = "\(day)/\(region)/\(service)/aws4_request"
        let stringToSign = ["AWS4-HMAC-SHA256",
                            amzDate,
                            scope,
                            hex(Data(SHA256.hash(data: Data(canonicalRequest.utf8))))].joined(separator: "\n")

        var key = hmac(key: Data(("AWS4" + secretKey).utf8), day)
        key = hmac(key: key, region)
        key = hmac(key: key, service)
        key = hmac(key: key, "aws4_request")
        let signature = hex(hmac(key: key, stringToSign))

        return "AWS4-HMAC-SHA256 Credential=\(accessKeyId)/\(scope), SignedHeaders=\(signedHeaders), Signature=\(signature)"
    }

    /// "20260102T030405Z", in UTC.
    static func timestamp(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? calendar.timeZone
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let day: String = pad(parts.year ?? 0, 4) + pad(parts.month ?? 0, 2) + pad(parts.day ?? 0, 2)
        let time: String = pad(parts.hour ?? 0, 2) + pad(parts.minute ?? 0, 2) + pad(parts.second ?? 0, 2)
        return day + "T" + time + "Z"
    }

    /// Encodes each segment of a path and keeps the slashes.
    static func encodePath(_ path: String) -> String {
        let encoded = path
            .split(separator: "/", omittingEmptySubsequences: false)
            .map { uriEncode(String($0)) }
            .joined(separator: "/")
        return encoded.hasPrefix("/") ? encoded : "/" + encoded
    }

    /// Percent-encodes every byte except A–Z, a–z, 0–9, "-", "_", "." and "~".
    static func uriEncode(_ text: String) -> String {
        var result = ""
        for byte in text.utf8 {
            if unreserved.contains(byte) {
                result.append(Character(UnicodeScalar(byte)))
            } else {
                result += "%" + (byte < 16 ? "0" : "") + String(byte, radix: 16, uppercase: true)
            }
        }
        return result
    }

    private static let unreserved = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~".utf8)

    private static func pad(_ value: Int, _ width: Int) -> String {
        let digits = String(value)
        return String(repeating: "0", count: max(0, width - digits.count)) + digits
    }

    private static func hmac(key: Data, _ text: String) -> Data {
        let code = HMAC<SHA256>.authenticationCode(for: Data(text.utf8), using: SymmetricKey(data: key))
        return Data(code)
    }

    private static func hex(_ data: Data) -> String {
        var result = ""
        for byte in data {
            result += (byte < 16 ? "0" : "") + String(byte, radix: 16)
        }
        return result
    }
}

// MARK: Upload

/// Everything one upload needs. Lives in memory only; see S3Settings.
struct S3Config {
    var bucket: String
    var region: String
    var accessKeyId: String
    var secretKey: String
}

enum S3UploadError: Error, LocalizedError {
    case badAddress
    case noResponse
    case rejected(status: Int, code: String?, message: String?)

    var errorDescription: String? {
        switch self {
        case .badAddress:
            return "the bucket or region is not a valid name"
        case .noResponse:
            return "S3 did not answer"
        case .rejected(let status, let code, let message):
            var text = "S3 answered \(status)"
            if let code {
                text += " \(code)"
            }
            if let message {
                text += ": \(message)"
            }
            if let hint = S3UploadError.hint(status: status, code: code) {
                text += " (\(hint))"
            }
            return text
        }
    }

    private static func hint(status: Int, code: String?) -> String? {
        switch code {
        case "SignatureDoesNotMatch": return "check the secret access key"
        case "InvalidAccessKeyId": return "check the access key ID"
        case "NoSuchBucket": return "check the bucket name"
        case "AccessDenied": return "check the bucket name and that the key is the uploader's"
        case "AuthorizationHeaderMalformed", "PermanentRedirect": return "check the region"
        case "RequestTimeTooSkewed": return "the phone's clock is wrong"
        default: return status == 301 ? "check the region" : nil
        }
    }
}

enum S3Uploader {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        // Seconds without any data moving, and seconds for the whole upload.
        configuration.timeoutIntervalForRequest = 120
        configuration.timeoutIntervalForResource = 900
        return URLSession(configuration: configuration)
    }()

    /// What one upload sends: a file read from disk, or a few bytes.
    enum Body {
        case file(URL)
        case data(Data)
    }

    typealias Answer = (Data?, URLResponse?, Error?) -> Void

    #if DEBUG
    /// Takes the place of the network and of the pauses between tries. Set by the
    /// unit tests' host and by each test, never by the app. It may answer from any thread.
    struct PretendServer {
        var pause: TimeInterval
        var receive: (URLRequest, Body, @escaping Answer) -> Void
    }
    static var pretendServer: PretendServer?
    #endif

    private static func send(_ request: URLRequest, _ body: Body, done: @escaping Answer) {
        #if DEBUG
        if let pretendServer {
            pretendServer.receive(request, body, done)
            return
        }
        #endif
        switch body {
        case .file(let url): session.uploadTask(with: request, fromFile: url, completionHandler: done).resume()
        case .data(let data): session.uploadTask(with: request, from: data, completionHandler: done).resume()
        }
    }

    /// Seconds to wait after a try, the first being 1.
    private static func pause(after number: Int) -> TimeInterval {
        #if DEBUG
        if let pretendServer { return pretendServer.pause }
        #endif
        return retryDelays[number - 1]
    }

    /// A signed PUT for `key` ("captures/name.zip"). Nil if the bucket or
    /// region cannot be part of a host name. Content-Type is not signed.
    static func putRequest(key: String,
                           contentType: String,
                           config: S3Config,
                           date: Date = Date()) -> URLRequest? {
        let host = "\(config.bucket).s3.\(config.region).amazonaws.com"
        let path = "/" + key
        let hostCharacters = Set("abcdefghijklmnopqrstuvwxyz0123456789-.")
        guard !config.bucket.isEmpty, !config.region.isEmpty,
              host.allSatisfy({ hostCharacters.contains($0) }),
              let url = URL(string: "https://\(host)\(SigV4.encodePath(path))") else {
            return nil
        }
        let signedHeaders = ["x-amz-content-sha256": SigV4.unsignedPayload]
        let authorization = SigV4.authorizationHeader(method: "PUT",
                                                      host: host,
                                                      path: path,
                                                      query: [:],
                                                      headers: signedHeaders,
                                                      region: config.region,
                                                      accessKeyId: config.accessKeyId,
                                                      secretKey: config.secretKey,
                                                      date: date)
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        request.setValue(SigV4.unsignedPayload, forHTTPHeaderField: "x-amz-content-sha256")
        request.setValue(SigV4.timestamp(date), forHTTPHeaderField: "x-amz-date")
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        return request
    }

    /// Seconds to wait before the second, third and fourth tries.
    static let retryDelays: [TimeInterval] = [2, 6, 15]

    /// Whether another try could succeed: a dropped or reset connection, a
    /// timeout, or a fault on S3's side. A refusal (403, bad address) is final.
    static func isWorthRetrying(_ failure: Error) -> Bool {
        if let rejected = failure as? S3UploadError {
            switch rejected {
            case .badAddress:
                return false
            case .noResponse:
                return true
            case .rejected(let status, let code, _):
                return status >= 500 || status == 408 || status == 429
                    || code == "RequestTimeout" || code == "SlowDown"
            }
        }
        let error = failure as NSError
        if error.domain == NSPOSIXErrorDomain {
            return true   // ECONNRESET, EPIPE and the like
        }
        guard error.domain == NSURLErrorDomain else { return false }
        switch URLError.Code(rawValue: error.code) {
        case .networkConnectionLost, .timedOut, .cannotConnectToHost,
             .cannotFindHost, .dnsLookupFailed, .notConnectedToInternet,
             .secureConnectionFailed, .badServerResponse,
             .requestBodyStreamExhausted, .internationalRoamingOff,
             .dataNotAllowed, .callIsActive:
            return true
        default:
            return false
        }
    }

    /// Uploads a file, streamed from disk. A dropped connection is tried again
    /// after a pause, up to four tries in all; `retrying` is told the number
    /// of the try about to start (2, 3, 4). Both closures run on the main
    /// queue; `completion` gets nil for success.
    static func upload(file: URL,
                       key: String,
                       contentType: String,
                       config: S3Config,
                       retrying: ((Int) -> Void)? = nil,
                       completion: @escaping (Error?) -> Void) {
        attempt(1, body: .file(file), key: key, contentType: contentType, config: config,
                retrying: retrying, completion: completion)
    }

    /// Uploads a small body held in memory, with the same retries.
    /// `completion` runs on the main queue with nil for success.
    static func upload(data body: Data,
                       key: String,
                       contentType: String,
                       config: S3Config,
                       completion: @escaping (Error?) -> Void) {
        attempt(1, body: .data(body), key: key, contentType: contentType, config: config,
                retrying: nil, completion: completion)
    }

    /// One try. Each try is signed afresh, because a signature carries the time.
    private static func attempt(_ number: Int,
                                body: Body,
                                key: String,
                                contentType: String,
                                config: S3Config,
                                retrying: ((Int) -> Void)?,
                                completion: @escaping (Error?) -> Void) {
        guard let request = putRequest(key: key, contentType: contentType, config: config) else {
            DispatchQueue.main.async { completion(S3UploadError.badAddress) }
            return
        }
        send(request, body) { data, response, error in
            let failure = outcome(data: data, response: response, error: error)
            guard let failure, number <= retryDelays.count, isWorthRetrying(failure) else {
                DispatchQueue.main.async { completion(failure) }
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + pause(after: number)) {
                retrying?(number + 1)
                attempt(number + 1, body: body, key: key, contentType: contentType, config: config,
                        retrying: retrying, completion: completion)
            }
        }
    }

    /// Nil for HTTP 200, otherwise what went wrong.
    static func outcome(data: Data?, response: URLResponse?, error: Error?) -> Error? {
        if let error {
            return error
        }
        guard let http = response as? HTTPURLResponse else {
            return S3UploadError.noResponse
        }
        if http.statusCode == 200 {
            return nil
        }
        // S3 describes an error in a small XML body. Only Code and Message
        // are used; the rest can repeat the access key ID.
        let body = String(data: data ?? Data(), encoding: .utf8) ?? ""
        return S3UploadError.rejected(status: http.statusCode,
                                      code: element("Code", in: body),
                                      message: element("Message", in: body))
    }

    /// The text of the first `<name>…</name>` in `xml`.
    static func element(_ name: String, in xml: String) -> String? {
        guard let open = xml.range(of: "<\(name)>"),
              let close = xml.range(of: "</\(name)>", range: open.upperBound..<xml.endIndex) else {
            return nil
        }
        let text = String(xml[open.upperBound..<close.lowerBound])
        return text.isEmpty ? nil : text
    }
}
