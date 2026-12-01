module tone;

public float3 tone(float3 color, float exposure) {
    return color * exposure;
}
