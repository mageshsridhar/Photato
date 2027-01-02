import Foundation

/// Zero-dependency HTTP client for the personal Photato Cloudflare Worker scheduler.
public struct CloudflareSchedulerClient: Sendable {
    private let transport: any HTTPTransport
    private let b2Client: BackblazeB2Client

    public init(transport: any HTTPTransport = URLSessionHTTPTransport()) {
        self.transport = transport
        self.b2Client = BackblazeB2Client(transport: transport)
    }

    public func verifyHealth(credentials: SchedulerCredentials) async throws -> SchedulerHealthStatus {
        let req = try buildRequest(path: "/health", method: "GET", credentials: credentials)
        let (data, resp) = try await transport.send(req)
        guard (200..<300).contains(resp.statusCode) else {
            throw SchedulerError.serverError(parseServerError(from: data, status: resp.statusCode))
        }
        return try JSONDecoder().decode(SchedulerHealthStatus.self, from: data)
    }

    public func listSchedules(credentials: SchedulerCredentials) async throws -> [ScheduledInstagramPost] {
        let req = try buildRequest(path: "/schedules", method: "GET", credentials: credentials)
        let (data, resp) = try await transport.send(req)
        guard (200..<300).contains(resp.statusCode) else {
            throw SchedulerError.serverError(parseServerError(from: data, status: resp.statusCode))
        }
        let decoded = try makeWorkerDecoder().decode(ScheduleListEnvelope.self, from: data)
        return decoded.schedules.sorted { $0.scheduledAt < $1.scheduledAt }
    }

    /// Uploads framed JPEGs to Backblaze B2 and registers a scheduled job on the Cloudflare Worker.
    /// Automatically deletes staged B2 files if registering the schedule fails.
    public func schedulePost(
        jpegs: [Data],
        scheduledAt: Date,
        caption: String,
        username: String,
        sourcePostID: UUID?,
        sourcePhotoIDs: [UUID],
        b2: BackblazeB2Credentials,
        scheduler: SchedulerCredentials,
        onProgress: @Sendable (SchedulerStage) -> Void
    ) async throws -> ScheduledInstagramPost {
        guard !jpegs.isEmpty else {
            throw InstagramPublishError.noPhotos
        }
        guard jpegs.count <= 20 else {
            throw InstagramPublishError.tooManyPhotos(jpegs.count)
        }

        onProgress(.preparing)
        let session = try await b2Client.authorize(
            keyID: b2.keyID,
            applicationKey: b2.applicationKey,
            bucketNameOverride: b2.bucketName
        )

        let scheduleID = UUID().uuidString
        let prefix = "photato-scheduled/\(scheduleID)"
        var uploadedFiles: [B2UploadedFile] = []

        do {
            for (idx, jpeg) in jpegs.enumerated() {
                onProgress(.uploading(index: idx + 1, total: jpegs.count))
                let fileName = String(format: "%@-%02d.jpg", prefix, idx + 1)
                let uploaded = try await b2Client.uploadJPEG(jpeg, fileName: fileName, session: session)
                uploadedFiles.append(uploaded)
            }

            onProgress(.scheduling)
            let payload = CreateSchedulePayload(
                id: scheduleID,
                scheduledAt: Self.iso8601String(from: scheduledAt),
                caption: caption.trimmingCharacters(in: .whitespacesAndNewlines),
                username: username,
                sourcePostID: sourcePostID?.uuidString,
                sourcePhotoIDs: sourcePhotoIDs.map(\.uuidString),
                stagedFiles: uploadedFiles.map { ScheduledStagedFile(fileId: $0.fileID, fileName: $0.fileName) }
            )

            var req = try buildRequest(path: "/schedules", method: "POST", credentials: scheduler)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONEncoder().encode(payload)

            let (data, resp) = try await transport.send(req)
            guard (200..<300).contains(resp.statusCode) else {
                throw SchedulerError.serverError(parseServerError(from: data, status: resp.statusCode))
            }

            let envelope = try makeWorkerDecoder().decode(ScheduleSingleEnvelope.self, from: data)
            onProgress(.scheduled(envelope.schedule.scheduledAt))
            return envelope.schedule
        } catch {
            // Roll back staged B2 uploads if scheduling failed
            for file in uploadedFiles {
                await b2Client.deleteFile(file, session: session)
            }
            throw error
        }
    }

    public func updateSchedule(
        id: String,
        scheduledAt: Date,
        caption: String,
        credentials: SchedulerCredentials
    ) async throws -> ScheduledInstagramPost {
        let payload = UpdateSchedulePayload(
            scheduledAt: Self.iso8601String(from: scheduledAt),
            caption: caption.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        var req = try buildRequest(path: "/schedules/\(id)", method: "PATCH", credentials: credentials)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(payload)

        let (data, resp) = try await transport.send(req)
        guard (200..<300).contains(resp.statusCode) else {
            throw SchedulerError.serverError(parseServerError(from: data, status: resp.statusCode))
        }
        let envelope = try makeWorkerDecoder().decode(ScheduleSingleEnvelope.self, from: data)
        return envelope.schedule
    }

    public func publishNow(id: String, credentials: SchedulerCredentials) async throws -> ScheduledInstagramPost {
        let req = try buildRequest(path: "/schedules/\(id)/publish-now", method: "POST", credentials: credentials)
        let (data, resp) = try await transport.send(req)
        if let envelope = try? makeWorkerDecoder().decode(ScheduleSingleEnvelope.self, from: data) {
            if envelope.schedule.status == .failed, let err = envelope.schedule.lastError, !err.isEmpty {
                throw SchedulerError.serverError(err)
            }
            return envelope.schedule
        }
        guard (200..<300).contains(resp.statusCode) else {
            throw SchedulerError.serverError(parseServerError(from: data, status: resp.statusCode))
        }
        throw SchedulerError.invalidResponse("Unexpected response from scheduler.")
    }

    public func cancelSchedule(id: String, credentials: SchedulerCredentials) async throws {
        let req = try buildRequest(path: "/schedules/\(id)", method: "DELETE", credentials: credentials)
        let (data, resp) = try await transport.send(req)
        guard (200..<300).contains(resp.statusCode) else {
            throw SchedulerError.serverError(parseServerError(from: data, status: resp.statusCode))
        }
    }

    // MARK: - Helpers

    private func buildRequest(
        path: String,
        method: String,
        credentials: SchedulerCredentials
    ) throws -> URLRequest {
        let base = SchedulerCredentials.normalizedBaseURL(credentials.workerURL)
        guard !base.isEmpty, let url = URL(string: "\(base)\(path)"),
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
            throw SchedulerError.invalidConfiguration("Enter a valid Cloudflare Worker URL (e.g. https://photato-scheduler.yourname.workers.dev).")
        }
        let key = credentials.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            throw SchedulerError.invalidConfiguration("Enter your Worker API Key.")
        }

        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        return req
    }

    private func makeWorkerDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            if let seconds = try? container.decode(Double.self) {
                return Date(timeIntervalSince1970: seconds)
            }
            let raw = try container.decode(String.self)
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let d = fractional.date(from: raw) { return d }

            let standard = ISO8601DateFormatter()
            standard.formatOptions = [.withInternetDateTime]
            if let d = standard.date(from: raw) { return d }

            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid date: \(raw)")
        }
        return decoder
    }

    private static func iso8601String(from date: Date) -> String {
        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fmt.string(from: date)
    }

    private func parseServerError(from data: Data, status: Int) -> String {
        if let err = try? JSONDecoder().decode(WorkerErrorEnvelope.self, from: data),
           let msg = err.error, !msg.isEmpty {
            return msg
        }
        if status == 401 {
            return "Invalid Worker API Key."
        }
        return "HTTP \(status)"
    }
}

private struct CreateSchedulePayload: Encodable {
    let id: String
    let scheduledAt: String
    let caption: String
    let username: String
    let sourcePostID: String?
    let sourcePhotoIDs: [String]
    let stagedFiles: [ScheduledStagedFile]
}

private struct UpdateSchedulePayload: Encodable {
    let scheduledAt: String
    let caption: String
}

private struct ScheduleListEnvelope: Decodable {
    let schedules: [ScheduledInstagramPost]
}

private struct ScheduleSingleEnvelope: Decodable {
    let schedule: ScheduledInstagramPost
}

private struct WorkerErrorEnvelope: Decodable {
    let error: String?
}
