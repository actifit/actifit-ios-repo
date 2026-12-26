//
//  ArenaFeatured.swift
//  Actifit
//
//  The challenge shown big at the top of the Arena's Open tab: the website's featuredEvent()
//  (actifit-landingpage utils/arenaCatalog.js) and Android's ArenaLogic.featured. Foundation
//  only, so ActifitTests/ArenaFeaturedTests.swift checks it on the live challenge list.
//

import Foundation

enum ArenaFeatured {

    /// The line under the featured card. Being joined never changes the pick, only this.
    enum Line: Equatable {
        case join, joinUpcoming, joined, joinedUpcoming, joinedRoutine
    }

    private static let finishedStates: Set<String> = ["cancelled", "settled"]

    /// An official challenge RUNNING now; only when none is, the next one to start. nil when
    /// nothing qualifies. Data-driven: no ids or dates here.
    ///
    /// - Candidates: official, not cancelled or settled, with a start and an end, and an end
    ///   after the start (a missing or inverted window is never featured).
    /// - Among running ones: a Series first, then a routine challenge, then the longest window,
    ///   then the latest start. Among upcoming ones: the earliest start, then the same order.
    /// - Ties keep the list's order, as the website's stable sort does.
    static func pick(_ list: [ArenaChallenge], now: Date) -> ArenaChallenge? {
        let candidates = list.enumerated().filter { _, c in
            guard !c.id.isEmpty, c.originTier == "official", !finishedStates.contains(c.state),
                  let start = c.start, let end = c.end else { return false }
            return end > start
        }
        let live = candidates.filter { $0.element.start! <= now && $0.element.end! > now }
        if let best = live.min(by: { goesBefore($0, $1) }) { return best.element }
        let upcoming = candidates.filter { $0.element.start! > now }
        return upcoming.min(by: { a, b in
            let sa = a.element.start!, sb = b.element.start!
            return sa != sb ? sa < sb : goesBefore(a, b)
        })?.element
    }

    /// Series outranks any non-Series (even a routine one); routine breaks the tie.
    static func rank(_ c: ArenaChallenge) -> Int {
        return (c.recurrence == "Series" ? 2 : 0) + (ArenaLogic.isRoutine(c.metric) ? 1 : 0)
    }

    private static func goesBefore(_ a: (offset: Int, element: ArenaChallenge),
                                   _ b: (offset: Int, element: ArenaChallenge)) -> Bool {
        let x = a.element, y = b.element
        if rank(x) != rank(y) { return rank(x) > rank(y) }
        let wx = x.end!.timeIntervalSince(x.start!), wy = y.end!.timeIntervalSince(y.start!)
        if wx != wy { return wx > wy }
        if x.start! != y.start! { return x.start! > y.start! }
        return a.offset < b.offset
    }

    /// Whether the card shows it as upcoming (before its start) rather than live.
    static func isUpcoming(_ c: ArenaChallenge, now: Date) -> Bool {
        guard let start = c.start else { return false }
        return now < start
    }

    /// What the card says under the prizes. A joined user of a routine challenge does the
    /// routine and checks in; there is no report to post.
    static func line(joined: Bool, upcoming: Bool, routine: Bool) -> Line {
        if joined { return upcoming ? .joinedUpcoming : routine ? .joinedRoutine : .joined }
        return upcoming ? .joinUpcoming : .join
    }

    /// The pick changed (another one started, or this one ended): the card and the list redraw.
    static func sameId(_ a: ArenaChallenge?, _ b: ArenaChallenge?) -> Bool {
        return a?.id == b?.id
    }
}
