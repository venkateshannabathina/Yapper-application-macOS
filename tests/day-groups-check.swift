import Foundation

@main struct DayGroupsCheck {
    static func main() {
        let now = Calendar.current.startOfDay(for: Date()) + 43_200, day: TimeInterval = 86_400   // noon: no midnight edge
        let dates = [now, now - 60, now - day, now - 3 * day, now - 3 * day - 60]
        let groups = DayGroups.group(dates) { $0 }
        assert(groups.map(\.0).prefix(2) == ["Today", "Yesterday"])
        assert(groups.count == 3 && groups[0].1 == [now, now - 60] && groups[2].1.count == 2)
        assert(groups[2].0 == DayGroups.label(now - 3 * day))
        assert(DayGroups.group([Date](), by: { $0 }).isEmpty)
        print("PASS day groups: Today, Yesterday, then dates, in the order given")
    }
}
