import Foundation

/// A small numeric grammar. No user input is passed to an expression engine or a script.
enum CardCalculator {
    /// Returns nil for an incomplete line, a non-finite result, or text that isn't a calculation.
    static func result(_ input: String) -> String? {
        guard input.utf8.count <= 2048 else { return nil }
        var line = normalized(input)
        if line.last == "=" { line.removeLast() }
        var parser = Parser(tokens: Array(line))
        guard let value = try? parser.sum(depth: 0).number,
            parser.peek() == nil, parser.performedOperation, value.isFinite
        else { return nil }
        if value == 0 { return "0" }
        return String(format: "%.14g", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    private static func normalized(_ input: String) -> String {
        (input.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? input)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Leave common date and phone shapes intact unless explicitly asked for a result.
    static func resultOnReturn(_ line: String) -> String? {
        guard line.utf8.count <= 2048 else { return nil }
        let text = normalized(line)
        if !text.hasSuffix("=") {
            let dateOrPhone = #"^\+?(?:\d{4}[-/]\d{1,2}|\d{1,4}[-/]\d{1,4}[-/]\d{1,4}|\d{2,5}-\d{5,12})$"#
            guard text.range(of: dateOrPhone, options: .regularExpression) == nil else { return nil }
        }
        return result(line)
    }

    private struct Value {
        var number: Double
        var percentage = false
        init(_ number: Double) { self.number = number }
    }

    private struct Parser {
        enum Failure: Error { case invalid }
        let tokens: [Character]
        var index = 0
        var performedOperation = false

        mutating func peek() -> Character? {
            while index < tokens.count && tokens[index].isWhitespace { index += 1 }
            return index < tokens.count ? tokens[index] : nil
        }

        mutating func take(_ choices: String) -> Bool {
            guard let next = peek(), choices.contains(next) else { return false }
            index += 1
            return true
        }

        mutating func sum(depth: Int) throws -> Value {
            var value = try product(depth: depth)
            while let op = peek(), take("+-−") {
                performedOperation = true
                let right = try product(depth: depth)
                // Match a desk calculator: 80 + 10% = 88, whereas 80 × 10% = 8.
                let amount = right.percentage ? value.number * right.number : right.number
                value = Value(value.number + (op == "+" ? amount : -amount))
            }
            return value
        }

        mutating func product(depth: Int) throws -> Value {
            var value = try signed(depth: depth)
            while let op = peek(), take("*×xX/÷") {
                performedOperation = true
                let right = try signed(depth: depth)
                if op == "/" || op == "÷" {
                    guard right.number != 0 else { throw Failure.invalid }
                    value = Value(value.number / right.number)
                } else {
                    value = Value(value.number * right.number)
                }
            }
            return value
        }

        mutating func signed(depth: Int) throws -> Value {
            guard depth <= 48 else { throw Failure.invalid }
            if take("+") { return try signed(depth: depth + 1) }
            if take("-−") {
                var negative = try signed(depth: depth + 1)
                negative.number = -negative.number
                return negative
            }
            var value = try primary(depth: depth)
            if take("%") {
                performedOperation = true
                value.number /= 100
                value.percentage = true
            }
            if take("^") {
                performedOperation = true
                value = Value(pow(value.number, try signed(depth: depth + 1).number))
            }
            guard value.number.isFinite else { throw Failure.invalid }
            return value
        }

        mutating func primary(depth: Int) throws -> Value {
            if take("(") {
                let inner = try sum(depth: depth + 1)
                guard take(")") else { throw Failure.invalid }
                return inner
            }
            if take("π") { return Value(.pi) }
            if take("√") {
                guard depth < 48 else { throw Failure.invalid }
                performedOperation = true
                return Value(sqrt(try primary(depth: depth + 1).number))
            }
            let start = index
            while index < tokens.count && tokens[index].isNumber { index += 1 }
            if index < tokens.count && tokens[index] == "." {
                index += 1
                while index < tokens.count && tokens[index].isNumber { index += 1 }
            }
            if index < tokens.count && "eE".contains(tokens[index]) {
                index += 1
                if index < tokens.count && "+-".contains(tokens[index]) { index += 1 }
                while index < tokens.count && tokens[index].isNumber { index += 1 }
            }
            guard index > start, let number = Double(String(tokens[start..<index])),
                number.isFinite
            else { throw Failure.invalid }
            return Value(number)
        }
    }
}
