struct KeyboardLayoutSample: Sendable {
    let phrase: String
    let spelling: String

    static let all = [
        Self(phrase: "我们明天一起去吃饭", spelling: "womenmingtianyiqiquchifan"),
        Self(phrase: "这个周末你有什么安排", spelling: "zhegezhoumoniyoushenmeanpai"),
        Self(phrase: "我已经到家了你不用担心", spelling: "woyijingdaojialenibuyongdanxin"),
        Self(phrase: "今天的天气特别适合散步", spelling: "jintiandetianqitebieshihesanbu")
    ]
}
