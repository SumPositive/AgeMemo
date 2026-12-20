// 生年月日・記念日を、タイムゾーンに左右されない「年月日」として持つ
//
// 以前は端末のタイムゾーンの午前0時を Date（ある瞬間）として保存し、
// 表示のたびに端末のタイムゾーンで年月日へ戻していた。そのため日本で登録した
// 2000年1月1日が、米国では1999年12月31日になり、生年・年齢・学齢・九星も変わった。
// 年月日はそのまま持ち、保存も "2000-01-01" の文字列にする

import Foundation

struct CalendarDay: Hashable, Comparable, Sendable {
    let year: Int
    let month: Int
    let day: Int

    /// 実在する西暦の日付のときだけ作る（2月30日などは nil）
    init?(year: Int, month: Int, day: Int) {
        guard (1...12).contains(month), 1 <= day,
              day <= Self.numberOfDays(year: year, month: month) else { return nil }
        self.year = year
        self.month = month
        self.day = day
    }

    /// その瞬間が、指定した暦（タイムゾーン込み）で何年何月何日か
    init(_ date: Date, calendar: Calendar) {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        year = components.year ?? 0
        month = components.month ?? 1
        day = components.day ?? 1
    }

    /// 端末のタイムゾーンでの今日
    static func today(now: Date = .now, calendar: Calendar = AppConfig.gregorianCalendar) -> CalendarDay {
        CalendarDay(now, calendar: calendar)
    }

    static func < (lhs: CalendarDay, rhs: CalendarDay) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }

    /// 保存用の "2000-01-01"
    var isoString: String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }

    /// "2000-01-01" から作る。形が違えば nil
    init?(isoString: String) {
        let parts = isoString.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2])
        else { return nil }
        self.init(year: year, month: month, day: day)
    }

    /// 以前の版が保存した Date を年月日へ直した結果
    struct LegacyResolution: Equatable, Sendable {
        /// 画面に出す年月日
        let day: CalendarDay
        /// 登録した日付だと言い切れるか。false のときは推測で確定・上書きしない
        let isCertain: Bool
    }

    /// 以前の版が保存した Date を年月日へ直す。
    ///
    /// 以前は登録した端末のタイムゾーンの午前0時を保存していた。どの地域で登録したかは
    /// 日時だけでは決まらないので、世界のタイムゾーン（その日付の時差。1888年より前の
    /// 日本時間 +9:18:59 のような地方時も含む）で午前0時になるものをすべて集め、
    /// 示す日付が1つに決まるときだけ確定とする。
    ///
    /// 例えばハワイ（UTC−10）の 2000年1月1日 午前0時は、UTC+14 でも午前0時で、
    /// そちらでは1月2日になる。このように割れるときと、どこでも午前0時にならないときは
    /// 確定せず、これまでと同じく端末のタイムゾーンで読んだ日付を返す
    static func resolvingLegacy(_ date: Date, timeZone: TimeZone = .current) -> LegacyResolution {
        var current = Calendar(identifier: .gregorian)
        current.timeZone = timeZone
        let shown = CalendarDay(date, calendar: current)

        var days = Set<CalendarDay>()
        var calendar = Calendar(identifier: .gregorian)
        for identifier in TimeZone.knownTimeZoneIdentifiers {
            guard let zone = TimeZone(identifier: identifier) else { continue }
            calendar.timeZone = zone
            let time = calendar.dateComponents([.hour, .minute, .second, .nanosecond], from: date)
            guard time.hour == 0, time.minute == 0, time.second == 0, (time.nanosecond ?? 0) < 1_000_000 else { continue }
            days.insert(CalendarDay(date, calendar: calendar))
            if 1 < days.count { break }
        }
        if days.count == 1, let day = days.first {
            return LegacyResolution(day: day, isCertain: true)
        }
        return LegacyResolution(day: shown, isCertain: false)
    }

    /// 以前の版が名簿・バックアップに書いた日時（ISO 8601）を読む
    static func legacyDate(fromISO8601 text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text)
    }

    /// 名簿とカレンダーで同じ日に印を付ける。平年の2月29日は2月末とする
    static func observedDay(year: Int, month: Int, day: Int) -> Int {
        min(day, numberOfDays(year: year, month: month))
    }

    /// 今日を含む次の誕生日・記念日までを数える。登録日より前には繰り返さない
    func nextOccurrence(from today: CalendarDay) -> (year: Int, days: Int)? {
        var nextYear = max(year, today.year)
        let thisDay = Self.observedDay(year: nextYear, month: month, day: day)
        if (nextYear, month, thisDay) < (today.year, today.month, today.day) {
            nextYear += 1
        }
        // 端末の今日を確定した後は、夏時間の影響を受けない時刻帯で差を求める
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        let nextDay = Self.observedDay(year: nextYear, month: month, day: day)
        guard let start = calendar.date(from: DateComponents(year: today.year, month: today.month, day: today.day)),
              let end = calendar.date(from: DateComponents(year: nextYear, month: month, day: nextDay)),
              let days = calendar.dateComponents([.day], from: start, to: end).day else { return nil }
        return (nextYear, days)
    }

    private static func numberOfDays(year: Int, month: Int) -> Int {
        switch month {
        case 2:
            let isLeap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
            return isLeap ? 29 : 28
        case 4, 6, 9, 11:
            return 30
        default:
            return 31
        }
    }
}

extension CalendarDay: Codable {
    /// "2000-01-01" で読み書きする。以前の版の日時は Person が読み分ける
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        guard let day = CalendarDay(isoString: text) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "年月日として読めません: \(text)")
        }
        self = day
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(isoString)
    }
}
