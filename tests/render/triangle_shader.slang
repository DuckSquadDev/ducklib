struct VertexInput {
    float4 pos;
    float4 color;
};

struct VertexOutput {
    float4 pos : SV_Position;
    float4 color : COLOR;
};

struct Push {
    VertexInput* vertices;
};

[[vk::push_constant]] Push gPush;

[shader("vertex")]
VertexOutput vs_main(uint vid : SV_VertexID) {
    VertexInput v = gPush.vertices[vid];
    return { v.pos, v.color };
}