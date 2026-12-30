// swift-tools-version: 5.9
// SPDX-License-Identifier: GPL-3.0-only

import PackageDescription

let package = Package(
    name: "MadeiraVRPipeline",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [
        .library(name: "MadeiraVRPipeline", targets: ["MadeiraVRPipeline"]),
    ],
    targets: [
        .target(
            name: "MadeiraVRPipeline",
            path: ".",
            exclude: ["MadeiraVRHostAdapter.swift", "MadeiraALVRHostAdapter.swift", "StereoCompositor.metal", "README.md", "Tests"],
            sources: [
                "MadeiraVRPipelineContract.swift",
                "ALVRTransportContract.swift",
                "ALVRVideoPacketContract.swift",
                "MadeiraALVRVideoPipeline.swift",
                "MetalStereoCompositor.swift",
                "VideoToolboxEncoder.swift",
                "MadeiraALVRClientTrustStore.swift"
            ],
            linkerSettings: [
                .linkedFramework("Metal"),
                .linkedFramework("CoreVideo"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("VideoToolbox")
            ]
        ),
        .testTarget(
            name: "MadeiraVRPipelineTests",
            dependencies: ["MadeiraVRPipeline"],
            path: "Tests/MadeiraVRPipelineTests"
        ),
    ]
)
