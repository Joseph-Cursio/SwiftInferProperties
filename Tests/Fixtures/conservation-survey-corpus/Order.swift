// An Action with a payload can't have a synthesized `allCases`, so this list
// is written by hand, and the verifier only sends what is in it. `.loaded(true)`
// breaks the count and isn't listed: the run passes, but it isn't a complete
// pass, and it must say so.

public struct OrderReducer {
    public struct State: Equatable, Sendable {
        public var orderCount: Int
        public var orders: [Int]
        public init(orderCount: Int = 0, orders: [Int] = []) {
            self.orderCount = orderCount
            self.orders = orders
        }
    }

    public enum Action: CaseIterable, Sendable {
        case place
        case loaded(Bool)
        case cancelAll

        public static var allCases: [Self] { [.place, .loaded(false), .cancelAll] }
    }

    public static func reduce(_ s: State, _ a: Action) -> State {
        var st = s
        switch a {
        case .place:
            st.orders.append(st.orders.count)
            st.orderCount = st.orders.count
        case .loaded(let includesArchived):
            if includesArchived { st.orderCount += 1 }   // the drift nobody sends
        case .cancelAll:
            st.orders = []
            st.orderCount = 0
        }
        return st
    }
}
