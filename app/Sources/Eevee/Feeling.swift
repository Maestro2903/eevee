import Foundation

enum Feeling: CaseIterable {
    case love, laugh, sad, angry, surprised, sleepy, no, yes, music, curious, happy

    init?(hearing text: String) {
        let said = text.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
        guard let found = Self.signs.first(where: { said.range(of: "\\b(?:\($0.1))\\b", options: .regularExpression) != nil })?.0 else { return nil }
        self = found
    }

    private static let signs: [(Feeling, String)] = [
        (.sad, "not (?:so |very |that |really )?(?:good|great|happy|fine|okay|well|nice)|(?:isn't|wasn't|don't feel|didn't go) (?:good|great|well)|don't like|unhappy"),
        (.love, "(?:love|adore) (?:you|u|it|this|that)|i love|good (?:girl|boy|bot)|you're (?:the best|amazing|awesome|cute|perfect)|miss(?:ed)? you|cutie|sweet"),
        (.laugh, "ha(?:ha)+|lol|lmao|rofl|funny|hilarious|joke|jokes|laugh(?:ing)?"),
        (.angry, "angry|mad|furious|annoy(?:ed|ing)|irritat(?:ed|ing)|hate|stupid|idiot|shut up|useless|fuck(?:ing|ed)?|shit|bullshit|damn"),
        (.sad, "sad|sorry|cry(?:ing)?|upset|depressed|lonely|alone|hurts?|tired of|failed|fail|lost|died|dead|rejected|broke(?:n)?|worst|terrible|awful|bad (?:day|news)|stressed|worried|scared|kill me"),
        (.surprised, "wow|whoa|omg|oh my god|no way|what the (?:hell|heck)|really|seriously|unbelievable|crazy|insane|guess what|surprise"),
        (.sleepy, "sleep(?:y|ing)?|tired|exhausted|good ?night|yawn|bed ?time|nap"),
        (.music, "music|songs?|play|spotify|sing|dance|playlist|beat"),
        (.yes, "yes|yeah|yep|yup|exactly|correct|that's right|send it|do it|go ahead"),
        (.no, "no|nope|nah|don't|stop|cancel|never ?mind|wrong"),
        (.happy, "happy|good|great|nice|awesome|amazing|perfect|excellent|super|semma|thanks?|thank you|nandri|got (?:the|a) (?:job|offer|internship)|won|win|passed|congrat(?:s|ulations)|hi|hello|hey|good (?:morning|afternoon|evening)|yay"),
        (.curious, "what|who|where|when|why|how|which|find|search|look|show|tell me|check|open|unlock"),
    ]
}
