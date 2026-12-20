// 名簿に登録した人の名前と生年月日を端末内へ保存する

import Foundation
import Observation
import SwiftUI

struct Person: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var name: String
    /// 生年月日（記念日なら始まりの日）。タイムゾーンに左右されない年月日で持つ
    var birthDate: CalendarDay
    /// 厄年の判定に使う。既存データには無いので既定は未指定
    var gender: Gender
    /// 誕生日の人か、結婚記念日などの記念日か。既存データには無いので既定は誕生日
    var kind: PersonKind
    /// 以前の版が日時で保存し、年月日を言い切れなかった元の値（`CalendarDay.resolvingLegacy`）。
    /// 推測で確定しないよう、利用者が日付を保存し直すまでは元の日時のまま書き戻す
    var unconfirmedLegacyBirthDate: Date?

    /// 生年月日（記念日）を確かめてもらう必要があるか
    var needsBirthDateConfirmation: Bool { unconfirmedLegacyBirthDate != nil }

    init(
        id: UUID = UUID(),
        name: String,
        birthDate: CalendarDay,
        gender: Gender = .unspecified,
        kind: PersonKind = .birthday
    ) {
        self.id = id
        self.name = name
        self.birthDate = birthDate
        self.gender = gender
        self.kind = kind
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, birthDate, gender, kind
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        let text = try container.decode(String.self, forKey: .birthDate)
        if let day = CalendarDay(isoString: text) {
            birthDate = day
        } else if let legacy = CalendarDay.legacyDate(fromISO8601: text) {
            // 以前の版の日時。どこで登録しても同じ日付になるときだけ年月日に確定する
            let resolution = CalendarDay.resolvingLegacy(legacy)
            birthDate = resolution.day
            unconfirmedLegacyBirthDate = resolution.isCertain ? nil : legacy
        } else {
            throw DecodingError.dataCorruptedError(
                forKey: .birthDate, in: container, debugDescription: "生年月日を読めません: \(text)"
            )
        }
        // 性別・種別を持たない既存の名簿も読めるようにする
        gender = try container.decodeIfPresent(Gender.self, forKey: .gender) ?? .unspecified
        kind = try container.decodeIfPresent(PersonKind.self, forKey: .kind) ?? .birthday
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        if let unconfirmedLegacyBirthDate {
            // 確かめてもらうまでは元の日時のまま残し、推測した日付で上書きしない
            try container.encode(ISO8601DateFormatter().string(from: unconfirmedLegacyBirthDate), forKey: .birthDate)
        } else {
            try container.encode(birthDate, forKey: .birthDate)
        }
        try container.encode(gender, forKey: .gender)
        try container.encode(kind, forKey: .kind)
    }

    var birthYear: Int {
        birthDate.year
    }
}

struct PersonDocument: Codable {
    /// 2 から生年月日を "2000-01-01" の年月日で持つ（1 は端末の午前0時の日時だった）。
    /// 2 でも、年月日を言い切れなかった以前の日時は確かめてもらうまでそのまま残る
    static let currentVersion = 2

    let version: Int
    var people: [Person]
}

@MainActor
@Observable
final class PersonStore {
    private(set) var people: [Person] = []
    private(set) var lastError: PersonStoreError?

    /// 名簿ファイルを読めなかったときの理由。nil でないあいだは保護中で、
    /// 通常の追加・編集・削除・並べ替えではファイルへ書かない。
    /// 画面上は空の名簿になるため、そのまま保存すると元のデータを
    /// 新しい内容だけで上書きしてしまう。解除は復元（`replaceAll(with:replacingUnreadableFile:)`）だけ
    private var unreadableFileError: PersonStoreError?

    /// 読めなかった名簿ファイルを守るため、変更を止めているか
    var isProtectingUnreadableFile: Bool { unreadableFileError != nil }

    private let fileURL: URL

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? Self.defaultFileURL()
        load()
    }

    @discardableResult
    func add(name: String, birthDate: CalendarDay, gender: Gender = .unspecified, kind: PersonKind = .birthday) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        // 並び順は利用者が決めるため、追加は末尾へ置くだけにする
        var replacement = people
        replacement.append(
            Person(
                name: String(trimmed.prefix(AppConfig.maximumPersonNameLength)),
                birthDate: birthDate,
                gender: gender,
                kind: kind
            )
        )
        return commit(replacement)
    }

    @discardableResult
    func update(id: UUID, name: String, birthDate: CalendarDay, gender: Gender = .unspecified, kind: PersonKind = .birthday) -> Bool {
        guard let index = people.firstIndex(where: { $0.id == id }) else { return false }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        var replacement = people
        replacement[index].name = String(trimmed.prefix(AppConfig.maximumPersonNameLength))
        replacement[index].birthDate = birthDate
        // 利用者が日付を保存し直したので、以前の日時は年月日に確定する
        replacement[index].unconfirmedLegacyBirthDate = nil
        replacement[index].gender = gender
        replacement[index].kind = kind
        // 生年を変えても手で決めた並びは保つ
        return commit(replacement)
    }

    @discardableResult
    func delete(id: UUID) -> Bool {
        var replacement = people
        replacement.removeAll { $0.id == id }
        return commit(replacement)
    }

    /// 種類別に表示しているときは、同じ種類の保存位置だけを入れ替える
    @discardableResult
    func move(from source: IndexSet, to destination: Int, within kind: PersonKind? = nil) -> Bool {
        let slots = people.indices.filter { kind == nil || people[$0].kind == kind }
        guard (0...slots.count).contains(destination),
              source.allSatisfy({ slots.indices.contains($0) }) else { return false }
        var group = slots.map { people[$0] }
        group.move(fromOffsets: source, toOffset: destination)
        var replacement = people
        for (slot, person) in zip(slots, group) {
            replacement[slot] = person
        }
        return commit(replacement)
    }

    /// 書き出し用に現在の名簿を渡す。
    /// 復元の巻き戻しが `replaceAll(with: snapshot())` を使うため、
    /// 読み込み側と同じ正規化を通して往復で変わらないようにする
    func snapshot() -> [Person] {
        Self.normalized(people)
    }

    /// 読み込んだ内容を保存できた場合だけ、現在の名簿と置き換える。
    ///
    /// 名簿ファイルを読めずに保護しているあいだは、`replacingUnreadableFile` が
    /// true のとき（書き出したファイルからの復元）だけ書く。そのときも
    /// 読めなかったファイルは別名で残してから書く
    func replaceAll(with people: [Person], replacingUnreadableFile: Bool = false) throws {
        // 追加や編集と同じ形へそろえる。通さないと、前の版や手を加えた
        // ファイルから上限を超える名前がそのまま入り、あとで編集したときに
        // 黙って切り詰められる
        let normalized = Self.normalized(people)
        if let unreadableFileError {
            guard replacingUnreadableFile else {
                lastError = unreadableFileError
                throw unreadableFileError
            }
            do {
                try UnreadableStoreFile.setAside(fileURL)
            } catch {
                lastError = .saveFailed
                throw PersonStoreError.saveFailed
            }
            self.unreadableFileError = nil
        }
        do {
            try write(normalized)
            self.people = normalized
            lastError = nil
        } catch {
            lastError = unreadableFileError ?? .saveFailed
            throw PersonStoreError.saveFailed
        }
    }

    /// 保存する形へそろえる。名前の前後の空白を落とし、上限の長さに収める。
    ///
    /// `snapshot()` が返す形もこれと同じなので、
    /// `replaceAll(with: snapshot())` は元へ戻す操作として使える
    static func normalized(_ people: [Person]) -> [Person] {
        var seenIDs: Set<UUID> = []
        return people.compactMap { person in
            var person = person
            person.name = String(
                person.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    .prefix(AppConfig.maximumPersonNameLength)
            )
            // 空名・重複ID・表示範囲外の日付は一覧から正しく操作できないため除く
            guard !person.name.isEmpty,
                  AppConfig.yearRange.contains(person.birthYear),
                  seenIDs.insert(person.id).inserted
            else { return nil }
            return person
        }
    }

    private func load() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do {
            let data = try Data(contentsOf: fileURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let document = try decoder.decode(PersonDocument.self, from: data)
            // version 1 は日付を日時（ISO 8601）で持っていた。2 から年月日の文字列
            guard (1...PersonDocument.currentVersion).contains(document.version) else {
                // 新しい版のアプリで保存した名簿など。上書きしないよう保護する
                lastError = .unsupportedFormat
                unreadableFileError = .unsupportedFormat
                return
            }
            let normalized = Self.normalized(document.people)
            people = normalized
            // 旧版や不整合データも次回から同じ形で読めるよう保存し直す。
            // 日時で持っていた日付は、年月日へ直したこの時点の値で固定する
            if normalized != document.people || document.version != PersonDocument.currentVersion {
                do {
                    try write(normalized)
                } catch {
                    lastError = .saveFailed
                }
            }
        } catch {
            // 壊れたファイルや読めないファイル。上書きしないよう保護する
            lastError = .loadFailed
            unreadableFileError = .loadFailed
        }
    }

    /// 保存できた場合だけ画面上の名簿を差し替える
    private func commit(_ replacement: [Person]) -> Bool {
        do {
            try write(replacement)
            people = replacement
            lastError = nil
            return true
        } catch {
            // 保護中は読み込めなかった理由を出し続ける
            lastError = unreadableFileError ?? .saveFailed
            return false
        }
    }

    /// 指定された名簿を端末へ原子的に保存する。
    /// 読めなかったファイルを保護しているあいだは書かない（すべての保存がここを通る）
    private func write(_ people: [Person]) throws {
        if let unreadableFileError { throw unreadableFileError }
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(PersonDocument(version: PersonDocument.currentVersion, people: people))
        try data.write(to: fileURL, options: .atomic)
    }

    private static func defaultFileURL() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("AgeMemo", isDirectory: true)
            .appendingPathComponent("people.json", isDirectory: false)
    }
}
