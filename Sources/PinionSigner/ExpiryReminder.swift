import Foundation

/// When to say that a certificate is about to end.
public struct ExpiryReminder: Sendable, Equatable {
    public let days: Int
    public let date: Date

    /// A month, a week and a day before, at ten in the morning. Any that would be in the past are left out.
    /// - Parameter isShort: It only lasts a week to begin with, so it's two days and one.
    public static func all(before expiry: Date, isShort: Bool = false, now: Date = Date(), calendar: Calendar = .current) -> [ExpiryReminder] {
        (isShort ? [2, 1] : [30, 7, 1]).compactMap { days in
            guard
                let day = calendar.date(byAdding: .day, value: -days, to: expiry),
                let date = calendar.date(bySettingHour: 10, minute: 0, second: 0, of: day), date > now, date < expiry
            else { return nil }
            return ExpiryReminder(days: days, date: date)
        }
    }
}
