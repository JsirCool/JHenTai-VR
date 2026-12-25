#pragma once
// Two depth layers, 384x384 each. Per-instance attributes are 16 half floats.
struct SplatPass {
    static constexpr UINT count=384*384*2, side=1280;
    ComPtr<ID3D11Buffer> points,params;
    ComPtr<ID3D11ShaderResourceView> view;
    ComPtr<ID3D11VertexShader> vs;
    ComPtr<ID3D11PixelShader> ps;
    ComPtr<ID3D11BlendState> blend;
    ComPtr<ID3D11RasterizerState> raster;
    bool dirty=true;
    void load(ID3D11Device* dev,const BYTE* src){
        view.Reset();points.Reset();dirty=true;
        if(!src)return;
        if(!vs) init(dev);
        D3D11_BUFFER_DESC desc{};
        desc.ByteWidth=count*32;desc.BindFlags=D3D11_BIND_SHADER_RESOURCE;
        desc.Usage=D3D11_USAGE_IMMUTABLE;
        D3D11_SUBRESOURCE_DATA data{src,0,0};
        checkHR(dev->CreateBuffer(&desc,&data,&points));
        D3D11_SHADER_RESOURCE_VIEW_DESC d{};d.Format=DXGI_FORMAT_R16G16B16A16_FLOAT;
        d.ViewDimension=D3D11_SRV_DIMENSION_BUFFER;d.Buffer.NumElements=count*4;
        checkHR(dev->CreateShaderResourceView(points.Get(),&d,&view));
    }
    void init(ID3D11Device* dev){
        const char code[]=R"(
cbuffer Camera : register(b0){float4 page;float4 eye;float4 size;};
struct V {float4 pos:SV_Position;float2 delta:TEXCOORD0;float4 color:COLOR0;};
Buffer<float4> src : register(t0);
V vertex(uint vertexID:SV_VertexID){
 uint k=vertexID/6*4;
 uint id=vertexID%6;
 id=id<3?id:6-id;
 float4 c=src[k+3];
 V o=(V)0;
 if(c.w<.045){o.pos=float4(-3,-3,0,1);return o;}
 float4 p=src[k],a=src[k+1],b=src[k+2];
 float2 uv=page.xy+(p.xy*.5+.5)*page.zw;
 float2 base=(uv-.5)*size.xy;
 // Keep the original camera image registered at the reference plane.
 float depthScale=eye.w*min(size.x*page.z,size.y*page.w)*.21;
 float h=p.z*depthScale;
 float dist=max(.2,size.z+eye.z);
 float denom=max(.15,dist-h);
 float2 delta=(base*(.35*eye.z/max(.2,size.z))-eye.xy)*h/denom;
 delta=clamp(delta/size.xy,-.017,.017)*size.xy;
 float2 projected=base+delta;
 float3 dz=b.yzw*depthScale;
 float3 dx=float3(p.w,a.xy)*(.5*page.z)+(.35*base.x*eye.z/size.z-eye.x)*dist/(denom*denom*size.x)*dz;
 float3 dy=float3(a.zw,b.x)*(.5*page.w)+(.35*base.y*eye.z/size.z-eye.y)*dist/(denom*denom*size.y)*dz;
 // Cholesky of projected covariance with a sampling footprint for the reduced grid.
 float2 floorSigma=.60*page.zw/384;
 float sx=sqrt(dot(dx,dx)+floorSigma.x*floorSigma.x);
 float syx=dot(dx,dy)/sx;
 float sy=sqrt(max(0,dot(dy,dy)-syx*syx)+floorSigma.y*floorSigma.y);
 float2 t=(float2(id&1,id>>1)*2-1)*2.15;
 float2 offset=float2(min(.005,sx)*t.x,clamp(syx,-.005,.005)*t.x+min(.005,sy)*t.y);
 float2 q=projected/size.xy+offset;
 o.pos=float4(q*float2(2,-2),0,1);
 // Store premultiplied inverse flow, never low-resolution scene RGB.
 o.delta=t;o.color=float4(.5-24*delta/size.xy,p.z+.5,c.w);
 if(any(abs(p.xy)>1.04))o.pos=float4(-3,-3,0,1);
 return o;
}
float4 pixel(V i):SV_Target {
 float2 uv=i.pos.xy/1280;
 float2 d=min(uv-page.xy,page.xy+page.zw-uv);
 float edge=saturate(min(d.x,d.y)*300);
 float a=saturate(i.color.a*exp(-.5*dot(i.delta,i.delta)))*edge;
 return float4(i.color.rgb*a,a);
}
)";
        auto compile=[&](const char* name,const char* profile){
            ComPtr<ID3DBlob> blob,err;
            auto hr=D3DCompile(code,strlen(code),nullptr,nullptr,nullptr,name,profile,D3DCOMPILE_OPTIMIZATION_LEVEL3,0,&blob,&err);
            if(FAILED(hr))throw std::runtime_error(err?static_cast<char*>(err->GetBufferPointer()):"splat compile");
            return blob;
        };
        auto v=compile("vertex","vs_5_0"),p=compile("pixel","ps_5_0");
        checkHR(dev->CreateVertexShader(v->GetBufferPointer(),v->GetBufferSize(),nullptr,&vs));
        checkHR(dev->CreatePixelShader(p->GetBufferPointer(),p->GetBufferSize(),nullptr,&ps));

        D3D11_BUFFER_DESC d{};d.ByteWidth=48;d.BindFlags=D3D11_BIND_CONSTANT_BUFFER;
        checkHR(dev->CreateBuffer(&d,nullptr,&params));
        D3D11_BLEND_DESC state{};
        state.RenderTarget[0]={TRUE,D3D11_BLEND_ONE,D3D11_BLEND_INV_SRC_ALPHA,D3D11_BLEND_OP_ADD,
            D3D11_BLEND_ONE,D3D11_BLEND_INV_SRC_ALPHA,D3D11_BLEND_OP_ADD,D3D11_COLOR_WRITE_ENABLE_ALL};
        checkHR(dev->CreateBlendState(&state,&blend));
        D3D11_RASTERIZER_DESC r{};r.FillMode=D3D11_FILL_SOLID;r.CullMode=D3D11_CULL_NONE;r.DepthClipEnable=TRUE;
        checkHR(dev->CreateRasterizerState(&r,&raster));
    }
    void draw(ID3D11DeviceContext* ctx,ID3D11RenderTargetView* target,const float* data){
        const float zero[4]{};
        ctx->ClearRenderTargetView(target,zero);
        ctx->OMSetRenderTargets(1,&target,nullptr);
        ctx->OMSetBlendState(blend.Get(),nullptr,~0u);
        ctx->RSSetState(raster.Get());
        D3D11_VIEWPORT vp{0,0,float(side),float(side),0,1};ctx->RSSetViewports(1,&vp);
        ctx->UpdateSubresource(params.Get(),0,nullptr,data,0,0);
        ctx->VSSetConstantBuffers(0,1,params.GetAddressOf());ctx->PSSetConstantBuffers(0,1,params.GetAddressOf());
        ctx->VSSetShaderResources(0,1,view.GetAddressOf());
        ctx->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
        ctx->VSSetShader(vs.Get(),nullptr,0);ctx->PSSetShader(ps.Get(),nullptr,0);
        ctx->Draw(6*count,0);
        ctx->OMSetRenderTargets(0,nullptr,nullptr);
        ctx->OMSetBlendState(nullptr,nullptr,~0u);ctx->RSSetState(nullptr);
        ctx->IASetInputLayout(nullptr);
        ID3D11ShaderResourceView* empty=nullptr;ctx->VSSetShaderResources(0,1,&empty);
    }
};
