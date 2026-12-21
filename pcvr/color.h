#pragma once
#include <d3dcompiler.h>
struct ColorPass {
    ComPtr<ID3D11VertexShader> vs;
    ComPtr<ID3D11PixelShader> ps;
    ComPtr<ID3D11Buffer> params;
    ComPtr<ID3D11SamplerState> sampler;
    ComPtr<ID3D11Texture2D> still;
    UINT w=0,h=0;
    float levels[4]={1,1,1,.18f};
    float page[4]{},strength=0;
    ComPtr<ID3D11ShaderResourceView> depth;
    void setDepth(ID3D11Device* gpu,const BYTE* bytes){
        D3D11_TEXTURE2D_DESC d{};
        d.Width=d.Height=518;d.MipLevels=d.ArraySize=d.SampleDesc.Count=1;
        d.Format=DXGI_FORMAT_R8_UNORM;d.BindFlags=D3D11_BIND_SHADER_RESOURCE;
        D3D11_SUBRESOURCE_DATA pixels{bytes,518,0};
        ComPtr<ID3D11Texture2D> t;
        checkHR(gpu->CreateTexture2D(&d,&pixels,&t));
        checkHR(gpu->CreateShaderResourceView(t.Get(),nullptr,depth.ReleaseAndGetAddressOf()));
    }
    void init(ID3D11Device* gpu){
        const char shader[]=R"(
cbuffer Grade : register(b0){float4 crop;float4 levels;float2 texel;float eye;float pad;float4 page;};
Texture2D img : register(t0);
Texture2D depthMap : register(t1);
SamplerState linearClamp : register(s0);
struct V {float4 p:SV_Position;float2 uv:TEXCOORD;};
V vertex(uint id:SV_VertexID){
 V v;v.uv=float2((id<<1)&2,id&2);
 v.p=float4(v.uv*float2(2,-2)+float2(-1,1),0,1);return v;
}
float4 pixel(V v):SV_Target{
 float2 uv=v.uv;
 if(eye!=0 && all(page.zw>0)){
   float2 q=(uv-page.xy)/page.zw;
   if(all(q>=0) && all(q<=1)){
     float2 t=float2(1.8/518,0);
     float nearZ=depthMap.SampleLevel(linearClamp,q,0).r*.5+
       (depthMap.SampleLevel(linearClamp,q+t,0).r+depthMap.SampleLevel(linearClamp,q-t,0).r+
        depthMap.SampleLevel(linearClamp,q+t.yx,0).r+depthMap.SampleLevel(linearClamp,q-t.yx,0).r)*.125;
     float edge=smoothstep(0,.04,min(q.x,1-q.x));
     uv.x+=eye*(nearZ-.5)*min(page.z,1)*.014*edge;
   }
 }
 float2 p=crop.xy+uv*crop.zw;
 float3 c=img.Sample(linearClamp,p).rgb;
 float3 avg=(img.Sample(linearClamp,p+float2(texel.x,0)).rgb+
  img.Sample(linearClamp,p-float2(texel.x,0)).rgb+
  img.Sample(linearClamp,p+float2(0,texel.y)).rgb+
  img.Sample(linearClamp,p-float2(0,texel.y)).rgb)*.25;
 c+=clamp(c-avg,-.12,.12)*levels.w;
 c=lerp(dot(c,float3(.2126,.7152,.0722)).xxx,c,levels.z);
 c=saturate(((c-.5)*levels.y+.5)*levels.x);
 // The XR target has an sRGB view. Decode display RGB exactly once.
 return float4(lerp(c/12.92,pow((c+.055)/1.055,2.4),step(.04045,c)),1);
})";
        auto compile=[&](const char* name,const char* model){
            ComPtr<ID3DBlob> bin,err;
            if(FAILED(D3DCompile(shader,sizeof(shader)-1,nullptr,nullptr,nullptr,name,model,0,0,&bin,&err)))
                throw std::runtime_error(err?(char*)err->GetBufferPointer():"Shader compilation failed");
            return bin;
        };
        auto v=compile("vertex","vs_5_0"),p=compile("pixel","ps_5_0");
        checkHR(gpu->CreateVertexShader(v->GetBufferPointer(),v->GetBufferSize(),nullptr,&vs));
        checkHR(gpu->CreatePixelShader(p->GetBufferPointer(),p->GetBufferSize(),nullptr,&ps));
        D3D11_BUFFER_DESC b{};b.ByteWidth=64;b.BindFlags=D3D11_BIND_CONSTANT_BUFFER;
        checkHR(gpu->CreateBuffer(&b,nullptr,&params));
        D3D11_SAMPLER_DESC s{};
        s.Filter=D3D11_FILTER_MIN_MAG_MIP_LINEAR;
        s.AddressU=s.AddressV=s.AddressW=D3D11_TEXTURE_ADDRESS_CLAMP;
        s.ComparisonFunc=D3D11_COMPARISON_NEVER;
        checkHR(gpu->CreateSamplerState(&s,&sampler));
    }
    void draw(ID3D11Device* gpu,ID3D11DeviceContext* ctx,ID3D11Texture2D* target,DXGI_FORMAT format,
              Bitmap& b,ID3D11Texture2D* source,const float* crop,float eye){
        float data[16]={0,0,1,1};
        data[10]=eye*strength;
        memcpy(data+12,page,16);
        if(!source){
            if(!still || w!=b.w || h!=b.h){
                D3D11_TEXTURE2D_DESC t{};
                t.Width=b.w;t.Height=b.h;t.MipLevels=t.ArraySize=t.SampleDesc.Count=1;
                t.Format=DXGI_FORMAT_R8G8B8A8_UNORM;t.BindFlags=D3D11_BIND_SHADER_RESOURCE;
                checkHR(gpu->CreateTexture2D(&t,nullptr,still.ReleaseAndGetAddressOf()));
                w=b.w;h=b.h;
            }
            if(eye<=0) ctx->UpdateSubresource(still.Get(),0,nullptr,b.pixels.data(),b.w*4,0);
            source=still.Get();
        }else memcpy(data,crop,16);
        memcpy(data+4,levels,16);
        D3D11_TEXTURE2D_DESC texture{};
        source->GetDesc(&texture);
        data[8]=1.f/texture.Width;data[9]=1.f/texture.Height;
        ctx->UpdateSubresource(params.Get(),0,nullptr,data,0,0);
        ComPtr<ID3D11ShaderResourceView> srv;
        ComPtr<ID3D11RenderTargetView> rtv;
        checkHR(gpu->CreateShaderResourceView(source,nullptr,&srv));
        D3D11_RENDER_TARGET_VIEW_DESC r{};
        r.Format=format;r.ViewDimension=D3D11_RTV_DIMENSION_TEXTURE2D;
        checkHR(gpu->CreateRenderTargetView(target,&r,&rtv));
        D3D11_VIEWPORT viewport{0,0,float(b.w),float(b.h),0,1};
        ctx->RSSetViewports(1,&viewport);
        ctx->OMSetRenderTargets(1,rtv.GetAddressOf(),nullptr);
        ctx->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
        ctx->VSSetShader(vs.Get(),nullptr,0);
        ctx->PSSetShader(ps.Get(),nullptr,0);
        ctx->PSSetConstantBuffers(0,1,params.GetAddressOf());
        ctx->PSSetSamplers(0,1,sampler.GetAddressOf());
        ctx->PSSetShaderResources(0,1,srv.GetAddressOf());
        ctx->PSSetShaderResources(1,1,depth.GetAddressOf());
        ctx->Draw(3,0);
        ctx->OMSetRenderTargets(0,nullptr,nullptr);
        ID3D11ShaderResourceView* empty=nullptr;
        ctx->PSSetShaderResources(0,1,&empty);
    }
};
