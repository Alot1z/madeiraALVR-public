// SPDX-License-Identifier: GPL-3.0-only

import Foundation

public enum StereoFrameContractError: Error, Equatable {
    case emptyDimensions
    case rowStrideTooSmall
    case bufferTooSmall
    case eyeDimensionsMismatch
    case outputDimensionsOverflow
}

public struct EyePlaneDescriptor: Equatable, Sendable {
    public let width: Int
    public let height: Int
    public let bytesPerRow: Int
    public let byteCount: Int

    public init(width: Int, height: Int, bytesPerRow: Int, byteCount: Int) throws {
        guard width > 0, height > 0 else { throw StereoFrameContractError.emptyDimensions }
        let (minimumRow, rowOverflow) = width.multipliedReportingOverflow(by: 4)
        guard !rowOverflow else { throw StereoFrameContractError.outputDimensionsOverflow }
        guard bytesPerRow >= minimumRow else { throw StereoFrameContractError.rowStrideTooSmall }
        let (requiredBytes, byteOverflow) = bytesPerRow.multipliedReportingOverflow(by: height)
        guard !byteOverflow else { throw StereoFrameContractError.outputDimensionsOverflow }
        guard byteCount >= requiredBytes else { throw StereoFrameContractError.bufferTooSmall }
        self.width = width
        self.height = height
        self.bytesPerRow = bytesPerRow
        self.byteCount = byteCount
    }
}

public struct StereoFrameDescriptor: Equatable, Sendable {
    public let sequence: UInt64
    public let presentationTimeNanoseconds: UInt64
    public let eyeWidth: Int
    public let eyeHeight: Int
    public let outputWidth: Int
    public let outputHeight: Int
    public let outputBytesPerRow: Int

    public init(
        sequence: UInt64,
        presentationTimeNanoseconds: UInt64,
        left: EyePlaneDescriptor,
        right: EyePlaneDescriptor
    ) throws {
        guard left.width == right.width, left.height == right.height else {
            throw StereoFrameContractError.eyeDimensionsMismatch
        }
        let (outputWidth, widthOverflow) = left.width.multipliedReportingOverflow(by: 2)
        let (outputBytesPerRow, rowOverflow) = outputWidth.multipliedReportingOverflow(by: 4)
        guard !widthOverflow, !rowOverflow else {
            throw StereoFrameContractError.outputDimensionsOverflow
        }
        self.sequence = sequence
        self.presentationTimeNanoseconds = presentationTimeNanoseconds
        self.eyeWidth = left.width
        self.eyeHeight = left.height
        self.outputWidth = outputWidth
        self.outputHeight = left.height
        self.outputBytesPerRow = outputBytesPerRow
    }
}
