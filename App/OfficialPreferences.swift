import Foundation

/// 官方 iOS Flutter 偏好的固定变换：只替换账号值，其他顶层键原样保留。
enum OfficialPreferences {
    static let accountKey = "flutter.tf_account_user_json"
    static let maximumBytes = 8_000_000

    private static func idText(_ value: Any?) -> String? {
        if let value = value as? String { return value }
        if let value = value as? NSNumber { return value.stringValue }
        return nil
    }

    static func replacingAccount(in original: Data, with account: String) throws -> Data {
        guard original.count <= maximumBytes, account.utf8.count >= 2, account.utf8.count <= 262_144,
              let object = try? JSONSerialization.jsonObject(with: Data(account.utf8)),
              let value = object as? [String: Any],
              let token = value["token"] as? String, OfficialAccountCodec.validToken(token),
              let user = value["userId"] as? String,
              user.range(of: OfficialAccountCodec.userPattern, options: .regularExpression) != nil,
              let extra = value["extra"] as? [String: Any], extra["userId"] as? String == user,
              extra["token"] as? String == token,
              let raw = extra["raw"] as? [String: Any],
              let current = raw["currentUser"] as? [String: Any],
              idText(current["userId"]) == user else {
            throw OfficialPreferencesError.invalidAccount
        }
        let parsed: Any
        do {
            parsed = try PropertyListSerialization.propertyList(from: original, options: [], format: nil)
        } catch {
            throw OfficialPreferencesError.invalidPropertyList
        }
        guard let dictionary = parsed as? [String: Any] else { throw OfficialPreferencesError.invalidPropertyList }
        var changed = dictionary
        changed[accountKey] = account
        let data: Data
        do {
            data = try PropertyListSerialization.data(fromPropertyList: changed, format: .binary, options: 0)
        } catch {
            throw OfficialPreferencesError.invalidPropertyList
        }
        try verify(original: dictionary, modified: data, account: account)
        return data
    }

    /// 回读后按原字典逐键比较，目标值必须逐字等于新载荷。
    static func verify(original: Data, modified: Data, account: String) throws {
        guard let before = try? PropertyListSerialization.propertyList(from: original, options: [], format: nil) as? [String: Any] else {
            throw OfficialPreferencesError.verificationFailed
        }
        try verify(original: before, modified: modified, account: account)
    }

    private static func verify(original: [String: Any], modified: Data, account: String) throws {
        guard let after = try? PropertyListSerialization.propertyList(from: modified, options: [], format: nil) as? [String: Any],
              after[accountKey] as? String == account else {
            throw OfficialPreferencesError.verificationFailed
        }
        for (key, value) in original where key != accountKey {
            guard let other = after[key], (other as AnyObject).isEqual(value) else {
                throw OfficialPreferencesError.verificationFailed
            }
        }
        guard after.keys.allSatisfy({ $0 == accountKey || original[$0] != nil }) else {
            throw OfficialPreferencesError.verificationFailed
        }
    }
}

enum OfficialPreferencesError: Error, Equatable {
    case invalidAccount
    case invalidPropertyList
    case verificationFailed
}
