#pragma once
#include <d3dcompiler.h>
struct ColorPass {
    ComPtr<ID3D11VertexShader> vs;
    ComPtr<ID3D11PixelShader> ps;
    ComPtr<ID3D11Buffer> params;
    ComPtr<ID3D11SamplerState> sampler;
    ComPtr<ID3D11Texture2D> still;
    UINT w=0,h=0;
    ID3D11ShaderResourceView* flow=nullptr;
    float cooling=0;
    float angularPixel=0; // estimated screen UV width of one eye pixel
    float levels[4]={1,1,1,.18f};
    float page[4]{},strength=0;
    ComPtr<ID3D11ShaderResourceView> depth;
    // Bound displacement gradients before warping either eye. Symmetric
    // forward/backward envelopes retain flat regions and avoid depth folds.
    static std::vector<BYTE> stabilizeDepth(const BYTE* bytes,int n=518){
        std::vector<BYTE> z(bytes,bytes+n*n);
        auto pass=[&](int step,int pitch,int limit){
            int lo[840],hi[840];
            for(int line=0;line<n;line++){
                BYTE* row=z.data()+line*pitch;
                lo[0]=hi[0]=row[0];
                for(int i=1;i<n;i++){
                    lo[i]=std::min<int>(row[i*step],lo[i-1]+limit);
                    hi[i]=std::max<int>(row[i*step],hi[i-1]-limit);
                }
                for(int i=n-2;i>=0;i--){
                    lo[i]=std::min(lo[i],lo[i+1]+limit);
                    hi[i]=std::max(hi[i],hi[i+1]-limit);
                }
                for(int i=0;i<n;i++) row[i*step]=BYTE((lo[i]+hi[i]+1)/2);
            }
        };
        pass(1,n,n==840?7:11);
        pass(n,1,n==840?9:14);
        // Separable binomial reconstruction removes staircase noise in the depth field,
        // leaving the source RGB (including text and line art) untouched.
        if(n==840){
            auto tmp=z;
            for(int pitch:{1,n}){
                for(int y=2;y<n-2;y++)for(int x=2;x<n-2;x++){
                    int k=y*n+x;
                    tmp[k]=BYTE((z[k-2*pitch]+4*z[k-pitch]+6*z[k]+4*z[k+pitch]+z[k+2*pitch]+8)/16);
                }
                z.swap(tmp);
            }
        }
        return z;
    }
    void setDepth(ID3D11Device* gpu,const BYTE* bytes,UINT side=518){
        if(side!=518 && side!=840) throw std::runtime_error("Invalid depth size");
        D3D11_TEXTURE2D_DESC d{};
        d.Width=d.Height=side;d.MipLevels=d.ArraySize=d.SampleDesc.Count=1;
        d.Format=DXGI_FORMAT_R8_UNORM;d.BindFlags=D3D11_BIND_SHADER_RESOURCE;
        auto stable=stabilizeDepth(bytes,side);
        D3D11_SUBRESOURCE_DATA pixels{stable.data(),side,0};
        ComPtr<ID3D11Texture2D> t;
        checkHR(gpu->CreateTexture2D(&d,&pixels,&t));
        checkHR(gpu->CreateShaderResourceView(t.Get(),nullptr,depth.ReleaseAndGetAddressOf()));
    }
    void init(ID3D11Device* gpu){
        const char shader[]=R"(
cbuffer Grade : register(b0){float4 crop;float4 levels;float2 texel;float eye;float footprint;float4 page;float4 kernel;float4 balance;};
Texture2D img : register(t0);
Texture2D depthMap : register(t1);
Texture2D motionField : register(t2);
SamplerState linearClamp : register(s0);
struct V {float4 p:SV_Position;float2 uv:TEXCOORD;};
V vertex(uint id:SV_VertexID){
 V v;v.uv=float2((id<<1)&2,id&2);
 v.p=float4(v.uv*float2(2,-2)+float2(-1,1),0,1);return v;
}
float2 field(float2 uv,float2 fallback){
 float4 f=motionField.SampleLevel(linearClamp,uv,0);
 return lerp(fallback,(f.xy/max(.001,f.a)-.5)/24,smoothstep(.18,.80,f.a));
}
float4 pixel(V v):SV_Target{
 float strain=0;
 float2 uv=v.uv;
 if(eye!=0 && all(page.zw>0)){
   float2 q=(uv-page.xy)/page.zw;
   if(all(q>=0) && all(q<=1)){
     uint dw,dh;depthMap.GetDimensions(dw,dh);
     float2 t=float2(1.35/dw,0);
     float nearZ=depthMap.SampleLevel(linearClamp,q,0).r*.5+
       (depthMap.SampleLevel(linearClamp,q+t,0).r+depthMap.SampleLevel(linearClamp,q-t,0).r+
        depthMap.SampleLevel(linearClamp,q+t.yx,0).r+depthMap.SampleLevel(linearClamp,q-t.yx,0).r)*.125;
     float2 border=smoothstep(0,.065,min(q,1-q));
     float edge=border.x*border.y;
     // Smooth high-disparity transitions before sampling the original image.
     float high=smoothstep(.4,1,abs(eye));
     float safeEye=eye*(1-.23*high);
     float2 shift=float2(safeEye*(nearZ-.5)*min(page.z,1)*.014,0);
     if(balance.y>0){
       float2 tex=float2(1.25/1280,0);
       float2 center=field(uv,shift);
       float2 mean=(field(uv+tex,center)+field(uv-tex,center)+
                    field(uv+tex.yx,center)+field(uv-tex.yx,center))*.25;
       shift=lerp(center,mean,.62);
     }
     shift*=edge;
     float2 slope=abs(ddx(shift))*crop.zw/texel+abs(ddy(shift))*crop.zw/texel;
     strain=smoothstep(.08,.41,max(slope.x,slope.y))*max(high,balance.y);
     uv+=shift;
   }
 }
 float2 p=crop.xy+uv*crop.zw;
 // Filter in page space before the runtime reprojects the layer. Both eyes
 // use the same footprint and a fixed kernel (no frame-to-frame jitter).
 float3 c=img.SampleLevel(linearClamp,p,0).rgb;
 float3 avg=(img.SampleLevel(linearClamp,p+float2(texel.x,0),0).rgb+
  img.SampleLevel(linearClamp,p-float2(texel.x,0),0).rgb+
  img.SampleLevel(linearClamp,p+float2(0,texel.y),0).rgb+
  img.SampleLevel(linearClamp,p-float2(0,texel.y),0).rgb)*.25;
 float reduction=footprint*crop.z/texel.x;
 float fade=smoothstep(.8,1.65,reduction);
 float3 detail=clamp(c-avg,-.12,.12);
 [branch] if(reduction>.85 && kernel.w<.002){
   // The outer pair contributes less than 0.2% at this scale.
   float2 dx=float2(kernel.x*texel.x,0),dy=float2(0,kernel.x*texel.y);
   float3 sides=img.SampleLevel(linearClamp,p+dx,0).rgb+img.SampleLevel(linearClamp,p-dx,0).rgb+
                img.SampleLevel(linearClamp,p+dy,0).rgb+img.SampleLevel(linearClamp,p-dy,0).rgb;
   float3 corners=img.SampleLevel(linearClamp,p+dx+dy,0).rgb+img.SampleLevel(linearClamp,p+dx-dy,0).rgb+
                  img.SampleLevel(linearClamp,p-dx+dy,0).rgb+img.SampleLevel(linearClamp,p-dx-dy,0).rgb;
   float norm=1+2*kernel.z;
   c=lerp(c,(c+kernel.z*(sides+kernel.z*corners))/(norm*norm),smoothstep(.85,1.7,reduction));
 }else if(reduction>.85){
   // Collapse adjacent Gaussian samples into bilinear taps. Never skip
   // a source texel, even if the projection is much smaller than the page.
   float offset[5]={-kernel.y,-kernel.x,0,kernel.x,kernel.y};
   float weight[5]={kernel.w,kernel.z,1,kernel.z,kernel.w};
   float3 filtered=0;
   [unroll] for(int y=0;y<5;y++){
     [unroll] for(int x=0;x<5;x++){
       float2 delta=float2(offset[x],offset[y])*texel;
       filtered+=weight[x]*weight[y]*img.SampleLevel(linearClamp,p+delta,0).rgb;
     }
   }
   float norm=1+2*(kernel.z+kernel.w);
   c=lerp(c,filtered/(norm*norm),smoothstep(.85,1.7,reduction));
 }
 // Subpixel integration only where the warp compresses or tilts strokes.
 float2 ax=ddx(p)*.33,ay=ddy(p)*.33;
 if(strain>0 && reduction<1.7){
   float3 aa=(img.SampleLevel(linearClamp,p+ax+ay,0).rgb+img.SampleLevel(linearClamp,p-ax+ay,0).rgb+
              img.SampleLevel(linearClamp,p+ax-ay,0).rgb+img.SampleLevel(linearClamp,p-ax-ay,0).rgb)*.25;
   c=lerp(c,aa,strain*(1-fade));
 }
 c+=detail*levels.w*(1-fade)*(1-strain);
 c=lerp(dot(c,float3(.2126,.7152,.0722)).xxx,c,levels.z);
 c=saturate(((c-.5)*levels.y+.5)*levels.x);
 c=saturate(c*float3(1-.09*balance.x,1-.06*balance.x,1+.035*balance.x));
 // Feather all four edges against the black XR surround in angular units.
 if(footprint>0){
   float uvHeight=footprint*crop.z*texel.y/(crop.w*texel.x);
   float2 edgeWidth=max(2*texel/crop.zw,1.85*float2(footprint,uvHeight));
   float2 cover=smoothstep(float2(0,0),edgeWidth,min(v.uv,1-v.uv));
   c*=cover.x*cover.y;
 }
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
        D3D11_BUFFER_DESC b{};b.ByteWidth=96;b.BindFlags=D3D11_BIND_CONSTANT_BUFFER;
        checkHR(gpu->CreateBuffer(&b,nullptr,&params));
        D3D11_SAMPLER_DESC s{};
        s.Filter=D3D11_FILTER_MIN_MAG_MIP_LINEAR;
        s.AddressU=s.AddressV=s.AddressW=D3D11_TEXTURE_ADDRESS_CLAMP;
        s.ComparisonFunc=D3D11_COMPARISON_NEVER;
        checkHR(gpu->CreateSamplerState(&s,&sampler));
    }
    void draw(ID3D11Device* gpu,ID3D11DeviceContext* ctx,ID3D11Texture2D* target,DXGI_FORMAT format,
              Bitmap& b,ID3D11Texture2D* source,const float* crop,float eye){
        float data[24]={0,0,1,1};
        data[20]=cooling;data[21]=flow?1.f:0.f;
        data[10]=eye*strength;
        data[11]=angularPixel;
        memcpy(data+12,page,16);
        if(!source){
            if(!still || w!=b.w || h!=b.h){
                D3D11_TEXTURE2D_DESC t{};
                t.Width=b.w;t.Height=b.h;t.MipLevels=t.ArraySize=t.SampleDesc.Count=1;
                t.Format=DXGI_FORMAT_R8G8B8A8_UNORM;t.BindFlags=D3D11_BIND_SHADER_RESOURCE;
                checkHR(gpu->CreateTexture2D(&t,nullptr,still.ReleaseAndGetAddressOf()));
                w=b.w;h=b.h;
            }
            if(eye<=0 && !b.pixels.empty()) ctx->UpdateSubresource(still.Get(),0,nullptr,b.pixels.data(),b.w*4,0);
            source=still.Get();
        }else memcpy(data,crop,16);
        memcpy(data+4,levels,16);
        D3D11_TEXTURE2D_DESC texture{};
        source->GetDesc(&texture);
        data[8]=1.f/texture.Width;data[9]=1.f/texture.Height;
        const float sigma=std::clamp(angularPixel*data[2]*texture.Width*.50f,.55f,2.45f);
        for(int pair=0;pair<2;pair++){
            float i=float(1+2*pair);
            float a=std::exp(-i*i/(2*sigma*sigma));
            float b2=std::exp(-(i+1)*(i+1)/(2*sigma*sigma));
            data[16+pair]=i+b2/(a+b2);
            data[18+pair]=a+b2;
        }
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
        ctx->PSSetShaderResources(2,1,&flow);
        ctx->Draw(3,0);
        ctx->OMSetRenderTargets(0,nullptr,nullptr);
        ID3D11ShaderResourceView* empty=nullptr;
        ctx->PSSetShaderResources(0,1,&empty);
        ctx->PSSetShaderResources(2,1,&empty);
    }
};

// GPU regression: shifting the sample phase by one texel on fine strokes
// should produce little contrast change at distance but retain near detail.
inline int testFilter(){
    ComPtr<ID3D11Device> gpu;
    ComPtr<ID3D11DeviceContext> ctx;
    checkHR(D3D11CreateDevice(nullptr,D3D_DRIVER_TYPE_HARDWARE,nullptr,0,nullptr,0,
        D3D11_SDK_VERSION,&gpu,nullptr,&ctx));
    ColorPass grade;
    grade.init(gpu.Get());
    Bitmap b{256,128};
    b.pixels.resize(b.w*b.h*4);
    for(UINT i=0;i<b.w*b.h;i++)
        memset(b.pixels.data()+i*4,(i%2)?255:0,4);
    D3D11_TEXTURE2D_DESC t{};
    t.Width=b.w;t.Height=b.h;t.MipLevels=t.ArraySize=t.SampleDesc.Count=1;
    t.Format=DXGI_FORMAT_R8G8B8A8_UNORM_SRGB;t.BindFlags=D3D11_BIND_RENDER_TARGET;
    ComPtr<ID3D11Texture2D> output,readback;
    checkHR(gpu->CreateTexture2D(&t,nullptr,&output));
    t.BindFlags=0;t.Usage=D3D11_USAGE_STAGING;t.CPUAccessFlags=D3D11_CPU_ACCESS_READ;
    checkHR(gpu->CreateTexture2D(&t,nullptr,&readback));
    int top=0,bottom=0,left=0,right=0;
    auto sample=[&](float footprint,float eye){
        grade.angularPixel=footprint/b.w;
        grade.draw(gpu.Get(),ctx.Get(),output.Get(),t.Format,b,nullptr,nullptr,eye);
        ctx->CopyResource(readback.Get(),output.Get());
        D3D11_MAPPED_SUBRESOURCE m{};
        checkHR(ctx->Map(readback.Get(),0,D3D11_MAP_READ,0,&m));
        auto pixel=(BYTE*)m.pData+64*m.RowPitch+64*4;
        if(grade.cooling==0 && (pixel[0]!=pixel[1] || pixel[1]!=pixel[2]))
            throw std::runtime_error("Non-neutral RGB");
        if(grade.cooling>0 && pixel[0]>=pixel[2]) throw std::runtime_error("Cooling failed");
        top=((BYTE*)m.pData)[64*4];
        bottom=((BYTE*)m.pData)[127*m.RowPitch+64*4];
        left=pixel[-64*4];right=pixel[(b.w-65)*4];
        std::vector<int> row;
        for(UINT x=16;x<b.w-16;x++) row.push_back(((BYTE*)m.pData)[64*m.RowPitch+x*4]);
        ctx->Unmap(readback.Get(),0);
        return row;
    };
    auto nearRow=sample(.8f,0),farRow=sample(3.f,0);
    int a=abs(nearRow[0]-nearRow[1]),bDiff=abs(farRow[0]-farRow[1]);
    for(float ratio:{2.5f,4.f,5.7f,8.f}){
        auto row=sample(ratio,0);
        bDiff=std::max(bDiff,abs(row[0]-row[1]));
    }
    std::fill(b.pixels.begin(),b.pixels.end(),255);
    grade.cooling=1;sample(3,0);grade.cooling=0;
    auto white=sample(3,0);
    std::cout<<"edge="<<top<<","<<bottom<<","<<left<<","<<right<<" center="<<white[0]<<std::endl;
    if(top>32 || bottom>32 || left>32 || right>32 || white[0]<250) return 1;
    std::vector<BYTE> depth(518*518,210);
    auto discontinuity=depth;
    for(int i=0;i<518*518;i++) discontinuity[i]=(i%518>258 && i/518>258)?255:0;
    auto limited=ColorPass::stabilizeDepth(discontinuity.data());
    for(int i=518;i<518*518;i++){
        if(i%518 && abs(limited[i]-limited[i-1])>11) return 1;
        if(abs(limited[i]-limited[i-518])>14) return 1;
    }
    if(limited.front()!=0 || limited.back()!=255) return 1;
    grade.setDepth(gpu.Get(),depth.data());
    grade.strength=.45f;grade.page[2]=grade.page[3]=1;
    for(UINT i=0;i<b.w*b.h;i++) memset(b.pixels.data()+i*4,(i%16<8)?255:0,4);
    auto l=sample(2,-1),r=sample(2,1);
    std::vector<BYTE> giant(840*840,210);
    grade.setDepth(gpu.Get(),giant.data(),840);
    if(sample(2,-1)==sample(2,1)) return 1;
    // A flat, neutral flow field must not erase single-texel strokes.
    for(UINT i=0;i<b.w*b.h;i++)memset(b.pixels.data()+i*4,(i%2)?255:0,4);
    D3D11_TEXTURE2D_DESC fd{};
    fd.Width=fd.Height=fd.ArraySize=fd.MipLevels=fd.SampleDesc.Count=1;
    fd.BindFlags=D3D11_BIND_SHADER_RESOURCE;fd.Format=DXGI_FORMAT_R32G32B32A32_FLOAT;
    float neutral[]={.5f,.5f,.5f,1};
    D3D11_SUBRESOURCE_DATA fill{neutral,16,0};
    ComPtr<ID3D11Texture2D> flow;
    ComPtr<ID3D11ShaderResourceView> field;
    checkHR(gpu->CreateTexture2D(&fd,&fill,&flow));
    checkHR(gpu->CreateShaderResourceView(flow.Get(),nullptr,&field));
    grade.flow=field.Get();grade.strength=1;
    auto restored=sample(.8f,-1);
    grade.flow=nullptr;
    if(restored!=nearRow)return 1;
    std::cout<<"Full-resolution neutral flow: match"<<std::endl;
    std::cout<<"phase_delta near="<<a<<" far="<<bDiff<<" stereo="<<(l!=r)<<std::endl;
    return a>240 && bDiff<45 && l!=r ? 0:1;
}
