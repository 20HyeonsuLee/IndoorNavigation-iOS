import simd
import Foundation

struct CoordinateTransformer {

    /// Server camera frame → ARKit/SceneKit camera frame.
    /// Raw debug mode: axis bridge disabled so route points are rendered through the server pose as-is.
    static let rtabCameraToARKit: simd_float4x4 = matrix_identity_float4x4

    /// Previous axis bridge. Keep it here so vertical/yaw correction can be reintroduced after raw visual check.
    private static let axisBridgeRtabCameraToARKit: simd_float4x4 = simd_float4x4(rows: [
        SIMD4<Float>( 0,  0,  1, 0),
        SIMD4<Float>( 0,  1,  0, 0),
        SIMD4<Float>(-1,  0,  0, 0),
        SIMD4<Float>( 0,  0,  0, 1)
    ])

    /// Position + vertical-axis debug mode.
    /// 서버 측위 position 을 AR 카메라 position 에 맞춘 뒤, server Z-up convention 만 AR Y-up 으로 재배치한다.
    /// 서버 quaternion/AR camera rotation 은 쓰지 않으므로 heading/yaw 보정은 없다.
    private static let usePositionOnlyAlignment: Bool = true
    private static let manualHorizontalYawOffsetRad: Float = .pi / 18  // +10°

    struct Input {
        /// camera position in server world (Z-up RH; 경로 step 좌표와 동일 frame)
        let serverPosition: simd_float3
        /// R_world_from_camera. simd_float4x4(quat) 의 회전부가 그대로 R_world_from_camera. .inverse 적용 X.
        /// camera frame = X right, Y forward, Z up.
        let serverQuaternion: simd_quatf
        /// ARKit world ← camera (frame.camera.transform 시점값)
        let arCameraPose: simd_float4x4
    }

    /// 서버 좌표(server world, Z-up RH) → ARKit world 변환.
    ///
    /// 카메라 frame 을 매개로 변환되므로 server world axes ↔ ARKit world axes 차이는
    /// arCameraPose 회전이 자동 흡수한다 (카메라 frame 변환만 axis-aware).
    ///
    ///   p_ARKit_world = arCameraPose · rtabCameraToARKit · T_W_from_C^{-1} · (serverPoint, 1)
    ///
    /// - T_W_from_C : [R(q) | serverPosition; 0 1]  (R(q) = R_world_from_camera, q 직접 사용)
    /// - rtabCameraToARKit : server camera frame → ARKit camera frame
    /// - arCameraPose : ARKit world ← ARKit camera (frame.camera.transform 시점값)
    /// - 서버 quat = R_world_from_camera. .inverse 적용 X.
    static func transform(serverPoint: simd_float3, input: Input) -> simd_float3 {
        if usePositionOnlyAlignment {
            let arOrigin = input.arCameraPose.columns.3
            let serverDelta = serverPoint - input.serverPosition
            let baseX = -serverDelta.y
            let baseZ = -serverDelta.x
            let c = cos(manualHorizontalYawOffsetRad)
            let s = sin(manualHorizontalYawOffsetRad)
            return simd_float3(
                arOrigin.x + baseX * c - baseZ * s,
                arOrigin.y + serverDelta.z,
                arOrigin.z + baseX * s + baseZ * c
            )
        }

        var T_W_from_C = simd_float4x4(input.serverQuaternion)
        T_W_from_C.columns.3 = simd_float4(input.serverPosition.x,
                                           input.serverPosition.y,
                                           input.serverPosition.z, 1)

        let W = input.arCameraPose * rtabCameraToARKit * T_W_from_C.inverse
        let p = simd_float4(serverPoint.x, serverPoint.y, serverPoint.z, 1)
        let result = W * p

        return simd_float3(result.x, result.y, result.z)
    }
}
