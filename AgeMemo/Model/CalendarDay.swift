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

    /// 以前の版が保存した Date を年月日へ直す。
    ///
    /// 以前は登録した端末のタイムゾーンの午前0時を保存していた。いまの端末の
    /// タイムゾーンで午前0時になるならそのまま、ならなければ日本時間、
    /// それでもなければ午前0時になる時差（いまの時差に近いもの）を探して読む。
    /// 海外へ移ってから開いても、登録したときの日付に戻せる
    static func migrating(_ date: Date, timeZone: TimeZone = .current) -> CalendarDay {
        var candidates = [timeZone]
        if let tokyo = TimeZone(identifier: "Asia/Tokyo") { candidates.append(tokyo) }
        for zone in candidates {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone
            let components = calendar.dateComponents([.hour, .minute, .second], from: date)
            if components.hour == 0, components.minute == 0, components.second == 0 {
                return CalendarDay(date, calendar: calendar)
            }
        }
        // 世界の時差（-12時間〜+14時間、15分刻み）から午前0時になるものを探す
        let current = timeZone.secondsFromGMT(for: date)
        let offsets = stride(from: -12 * 3600, through: 14 * 3600, by: 900)
            .filter { offset in
                let seconds = Int(date.timeIntervalSince1970.rounded()) + offset
                return seconds % 86_400 == 0
            }
            .sorted { abs($0 - current) < abs($1 - current) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: offsets.first ?? current) ?? timeZone
        return CalendarDay(date, calendar: calendar)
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
    /// "2000-01-01" で書く。読むときは以前の版の日時（ISO 8601）も受け付ける
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        if let day = CalendarDay(isoString: text) {
            self = day
            return
        }
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: text) {
            self = .migrating(date)
            return
        }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: text) {
            self = .migrating(date)
            return
        }
        throw DecodingError.dataCorruptedError(in: container, debugDescription: "年月日として読めません: \(text)")
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(isoString)
    }
}
