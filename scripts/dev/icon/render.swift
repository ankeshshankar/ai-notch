import Metal
import AppKit
import SwiftUI
// render <size> <samples> <out.png>, in the folder with scene.metal
let a = CommandLine.arguments
let size = Int(a[1])!, spp = Int(a[2])!, exposure: Float = 0.95, out = a[3]
let dev = MTLCreateSystemDefaultDevice()!
let src = try! String(contentsOfFile: "scene.metal", encoding: .utf8)
let lib: MTLLibrary
do { lib = try dev.makeLibrary(source: src, options: nil) } catch { print("shader error:\n\(error)"); exit(1) }
let trace = try! dev.makeComputePipelineState(function: lib.makeFunction(name: "trace")!)
let resolve = try! dev.makeComputePipelineState(function: lib.makeFunction(name: "resolve")!)
func tex(_ f: MTLPixelFormat) -> MTLTexture { let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: size, height: size, mipmapped: false); d.usage = [.shaderRead, .shaderWrite]; d.storageMode = .shared; return dev.makeTexture(descriptor: d)! }
let acc = tex(.rgba32Float), img = tex(.rgba8Unorm)
let zero = [Float](repeating: 0, count: size*size*4); acc.replace(region: MTLRegionMake2D(0,0,size,size), mipmapLevel: 0, withBytes: zero, bytesPerRow: size*16)
struct U { var frame: UInt32; var size: UInt32; var exposure: Float; var pad: Float }
let q = dev.makeCommandQueue()!; let t0 = Date()
func run(_ p: MTLComputePipelineState, _ f: Int) { let cb = q.makeCommandBuffer()!; let e = cb.makeComputeCommandEncoder()!; e.setComputePipelineState(p); e.setTexture(acc, index: 0); e.setTexture(img, index: 1); var u = U(frame: UInt32(f), size: UInt32(size), exposure: exposure, pad: 0); e.setBytes(&u, length: MemoryLayout<U>.size, index: 0); e.dispatchThreads(MTLSize(width: size, height: size, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1)); e.endEncoding(); cb.commit(); cb.waitUntilCompleted(); if let er = cb.error { print("gpu error", er); exit(1) } }
for f in 0..<spp { run(trace, f) }
run(resolve, 0)
var bytes = [UInt8](repeating: 0, count: size*size*4); img.getBytes(&bytes, bytesPerRow: size*4, from: MTLRegionMake2D(0,0,size,size), mipmapLevel: 0)
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let cg = CGContext(data: &bytes, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size*4, space: cs, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.makeImage()!
try! NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("\(spp) samples in \(String(format: "%.1f", Date().timeIntervalSince(t0))) s")
