// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "PlanTransport",
    platforms: [.macOS(.v15)],
    products: [.library(name:"PlanTransport",type:.static,targets:["PlanTransport"])],
    dependencies: [
        .package(url:"https://github.com/MacPaw/OpenAI.git",exact:"0.6.1"),
        .package(url:"https://github.com/apple/swift-nio.git",from:"2.90.0")
    ],
    targets: [.target(name:"PlanTransport",dependencies:[
        .product(name:"OpenAI",package:"OpenAI"),
        .product(name:"NIOCore",package:"swift-nio"),
        .product(name:"NIOPosix",package:"swift-nio"),
        .product(name:"NIOHTTP1",package:"swift-nio")
    ])],
    swiftLanguageModes:[.v5]
)
