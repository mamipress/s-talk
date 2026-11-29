import Foundation

/// Pure Swift objects for the inspector selftest (no @objc, not NSObject).
final class SwiftPerson {
    struct Address { var city: String; var zip: Int }
    var name = "Ada"
    var age = 36
    var tags = ["math", "engines"]
    var address = Address(city: "London", zip: 1815)
    private var secret = 42.5
    init() {}
}

final class SwiftEmployee {
    let person = SwiftPerson()
    var salary: Double = 1000
}
