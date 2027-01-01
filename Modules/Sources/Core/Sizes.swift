//
//  Sizes.swift
//  Core
//
//  Arithmetic on the sizes an archive states. They are what its headers say,
//  and a crafted header says anything up to 2^64 − 1, where Swift ends the app
//  on an overflow. So a size from an archive comes in through `Int(clamping:)`
//  or `Int64(clamping:)`; sizes are added with `sizeSum` or `addingClamped`,
//  which stop at the most there can be; a share of one, as a progress graph's
//  slot, is `scaled(_:of:)`; a part of a whole is `fraction(of:)`, from 0 to 1;
//  and a rate worked out in Double comes back through `Int64(saturating:)`.
//  `SizeArithmeticTests` scans the sources for a size added or multiplied
//  otherwise.
//

extension FixedWidthInteger {
    /// `self + other`, held within the type: past `.max` it is `.max`, below
    /// `.min` it is `.min`.
    public func addingClamped(_ other: Self) -> Self {
        let (sum, overflow) = addingReportingOverflow(other)
        return overflow ? (other < 0 ? .min : .max) : sum
    }

    /// `self × part ÷ whole` for a `part` from 0 to `whole`, worked out at
    /// double width so that the product can't overflow first; 0 for a `whole`
    /// of 0 or less.
    public func scaled(_ part: Self, of whole: Self) -> Self {
        guard whole > 0 else { return 0 }
        let part = Swift.min(Swift.max(part, 0), whole)
        return whole.dividingFullWidth(multipliedFullWidth(by: part)).quotient
    }
}

extension BinaryInteger {
    /// `self` as a part of `total`, from 0 to 1; 0 while the total is unknown,
    /// 0 or less.
    public func fraction<Total: BinaryInteger>(of total: Total) -> Double {
        guard total > 0 else { return 0 }
        return Swift.min(Swift.max(Double(self) / Double(total), 0), 1)
    }
}

extension Sequence {
    /// The sum of `size` over the elements, at most `.max`. An unknown size,
    /// below 0 as an `ArchiveItem` keeps it, counts as none.
    public func sizeSum<Size: FixedWidthInteger>(_ size: (Element) -> Size) -> Size {
        reduce(0) { $0.addingClamped(Swift.max(0, size($1))) }
    }
}

extension Int64 {
    /// `value` without its fraction, held within Int64; 0 for NaN. `Int64(_:)`
    /// ends the app on a Double past its range, and a rate worked out from
    /// sizes can be any.
    public init(saturating value: Double) {
        if value.isNaN {
            self = 0
        } else if value >= 0x1p63 {
            self = .max
        } else if value < -0x1p63 {
            self = .min
        } else {
            self = Int64(value)
        }
    }
}
