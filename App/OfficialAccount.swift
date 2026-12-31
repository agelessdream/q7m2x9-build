import Foundation

/// 官方 T-FAMILY 账号载荷。只从与 token 同源的 BFF home 响应构造，不读网页缓存。
enum OfficialAccountCodec {
    static let tokenPattern = "^[A-Za-z0-9._~+/=-]{16,16384}$"
    static let userPattern = "^[1-9][0-9]{0,31}$"

    static func validToken(_ token: String) -> Bool {
        token.range(of: tokenPattern, options: .regularExpression) != nil
    }

    static func validRequestId(_ id: String) -> Bool {
        id.range(of: "^[A-Za-z0-9-]{1,100}$", options: .regularExpression) != nil
    }

    private static func text(_ value: Any?) -> String? {
        if value is NSNull { return nil }
        if let value = value as? String { return value }
        if let value = value as? NSNumber { return value.stringValue }
        return nil
    }

    private static func field(_ object: [String: Any], _ key: String, fallback: String = "") -> String {
        text(object[key]) ?? fallback
    }

    /// 与安卓 OfficialAccountPayload 保持同一结构；仅写入已取得的 access token。
    static func create(token: String, user: [String: Any]) throws -> String {
        guard validToken(token) else { throw OfficialAccountError.invalidToken }
        let id = field(user, "userId")
        guard id.range(of: userPattern, options: .regularExpression) != nil else {
            throw OfficialAccountError.invalidProfile
        }
        let nickname = field(user, "nickName", fallback: field(user, "nickname"))
        let avatar = field(user, "headPortrait", fallback: field(user, "avatarUrl"))
        let phone = field(user, "phone")
        let email = field(user, "email")
        let extra: [String: Any] = [
            "token": token,
            "refreshToken": "",
            "expiresIn": 0,
            "userId": id,
            "nickname": nickname,
            "avatarUrl": avatar,
            "phone": phone,
            "email": email,
            "raw": ["currentUser": user],
        ]
        let payload: [String: Any] = [
            "userId": id,
            "token": token,
            "nickname": nickname,
            "avatarUrl": avatar,
            "phone": phone,
            "extra": extra,
        ]
        guard JSONSerialization.isValidJSONObject(payload) else { throw OfficialAccountError.invalidProfile }
        let data: Data
        do {
            data = try JSONSerialization.data(withJSONObject: payload, options: [.withoutEscapingSlashes])
        } catch {
            throw OfficialAccountError.invalidProfile
        }
        guard let json = String(data: data, encoding: .utf8) else { throw OfficialAccountError.invalidProfile }
        return json
    }

    /// 解析 BFF `/member-v2/my/home` 的有限响应；任何业务或形状错误都不落盘。
    static func fromHomeResponse(_ data: Data, token: String) throws -> String {
        guard data.count <= 262144,
              let object = try? JSONSerialization.jsonObject(with: data),
              let envelope = object as? [String: Any],
              let code = envelope["code"] as? NSNumber, code.intValue == 200,
              let user = envelope["data"] as? [String: Any] else {
            throw OfficialAccountError.invalidResponse
        }
        return try create(token: token, user: user)
    }
}

enum OfficialAccountError: Error, Equatable {
    case invalidToken
    case invalidResponse
    case invalidProfile
}
