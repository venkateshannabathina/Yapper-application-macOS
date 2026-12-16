import Foundation

/// Rows grouped by day for Home and the teleprompter list: Today, Yesterday, then full dates,
/// each group in the order the items come.
enum DayGroups {
    static func group<Item>(_ items: [Item], by date: (Item) -> Date) -> [(String, [Item])] {
        var order: [String] = [], groups: [String: [Item]] = [:]
        for item in items {
            let day = label(date(item))
            if groups[day] == nil { order.append(day) }
            groups[day, default: []].append(item)
        }
        return order.map { ($0, groups[$0]!) }
    }
    static func label(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(.dateTime.weekday(.wide).day().month(.wide).year())
    }
}
