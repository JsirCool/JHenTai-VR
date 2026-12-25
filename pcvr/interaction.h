#pragma once
#include <DirectXMath.h>

namespace vr {
using namespace DirectX;
inline XMVECTOR vec(XrVector3f p){return XMVectorSet(p.x,p.y,p.z,0);}
inline XMVECTOR quat(XrQuaternionf q){return XMVectorSet(q.x,q.y,q.z,q.w);}
inline XrVector3f xyz(FXMVECTOR a){return {XMVectorGetX(a),XMVectorGetY(a),XMVectorGetZ(a)};}
inline XrQuaternionf rotation(FXMVECTOR a){
    return {XMVectorGetX(a),XMVectorGetY(a),XMVectorGetZ(a),XMVectorGetW(a)};
}
inline XrPosef relative(XrPosef base,XrPosef from,XrPosef to){
    // DirectXMath multiplies quaternions in application order.
    auto delta=XMQuaternionMultiply(XMQuaternionConjugate(quat(from.orientation)),quat(to.orientation));
    auto q=XMQuaternionNormalize(XMQuaternionMultiply(quat(base.orientation),delta));
    return {rotation(q),xyz(vec(to.position)+XMVector3Rotate(vec(base.position)-vec(from.position),delta))};
}
inline float axis(float v){
    return copysignf(std::clamp((fabsf(v)-.18f)/.82f,0.f,1.f),v);
}
struct Grab {
    float damping=.78f;
    int owner=-1;
    XrPosef initial{},hand{},previous{},stage{},filtered{};
    float activity=0;
    bool lost=false;
    void begin(int i,XrPosef anchor,XrPosef pose){
        owner=i;initial=anchor;hand=previous=stage=filtered=pose;
        activity=0;lost=false;
    }
    static XrPosef mix(XrPosef a,XrPosef b,float t){
        return {rotation(XMQuaternionNormalize(XMQuaternionSlerp(quat(a.orientation),quat(b.orientation),t))),
                xyz(XMVectorLerp(vec(a.position),vec(b.position),t))};
    }
    void update(XrPosef pose,XrVector2f stick,float dt,XrPosef& anchor,float& width,float& distance){
        // Filter the physical grip as a rigid body. Averaging adjacent poses
        // suppresses alternating duplicate/catch-up tracking samples. Two
        // low-pass stages have no hard threshold that can stick on slow pans.
        const float d=std::clamp(damping,0.f,1.f);
        auto target=mix(pose,previous,.5f*d);
        previous=pose;
        const float error=XMVectorGetX(XMVector3Length(vec(target.position)-vec(filtered.position)));
        auto dq=XMQuaternionMultiply(XMQuaternionConjugate(quat(filtered.orientation)),quat(target.orientation));
        const float angle=2*XMVectorGetX(XMVector3Length(dq));
        const float drive=std::clamp(std::max(error/.065f,angle/.10f),0.f,1.f);
        activity+=(drive-activity)*(1-expf(-dt*(drive>activity?55.f:14.f)));
        const float hz=4.f+activity*11.f;
        const float alpha=1-d*expf(-6.2831853f*hz*dt);
        stage=mix(stage,target,alpha);
        filtered=mix(filtered,stage,alpha);
        anchor=relative(initial,hand,filtered);
        float x=axis(stick.x),y=axis(stick.y);
        if(fabsf(x)>fabsf(y)) width=std::clamp(width*expf(dt*x*.85f),.6f,4.5f);
        else distance=std::clamp(distance+dt*y*1.3f,.6f,4.f);
    }
};
// Apply the same filtered translation to both eyes. Preserve IPD and reject
// tiny changes in the reference camera, especially along the depth axis.
struct SceneCamera {
    XrVector3f center{}, halfIPD{};
    bool ready=false;
    void update(XrVector3f left,XrVector3f right,float dt,bool reset){
        auto mid=(vec(left)+vec(right))*.5f;
        auto half=(vec(right)-vec(left))*.5f;
        if(!ready || reset){
            center=xyz(mid);halfIPD=xyz(half);ready=true;return;
        }
        auto filter=[dt](XrVector3f& value,XMVECTOR target,float band){
            auto delta=target-vec(value);
            const float d=XMVectorGetX(XMVector3Length(delta));
            if(d<=band)return;
            float speed=std::clamp((d-band)/.025f,0.f,1.f);
            float gain=(1-(1-speed)*band/d)*(1-expf(-dt*(22+90*speed)));
            value=xyz(vec(value)+delta*gain);
        };
        filter(center,mid,.0025f);
        filter(halfIPD,half,.00065f);
    }
    XrVector3f eye(int i)const{
        return xyz(vec(center)+vec(halfIPD)*(i?1.f:-1.f));
    }
};
struct Dot {
    float x=.5f,y=.5f;
    bool visible=false;
    // Work in units of screen width so vertical and horizontal jitter
    // have the same physical threshold on portrait and landscape pages.
    void aim(float tx,float ty,float aspect,float dt){
        if(!visible){x=tx;y=ty;return;}
        float dx=tx-x,dy=ty-y;
        float gap=hypotf(dx,dy/aspect);
        constexpr float dead=.00085f;
        if(gap<=dead) return;
        float fast=std::clamp((gap-dead)/.022f,0.f,1.f);
        fast=fast*fast*(3-2*fast);
        float gain=(1.f-dead/gap)*(1.f-expf(-dt*(16.f+165.f*fast)));
        x+=gain*dx;y+=gain*dy;
    }
    XrSwapchain texture{};
    void place(XrCompositionLayerQuad& layer,XrSpace space,XrPosef anchor,float width,float aspect,
               float distance,float offset,float angle,bool down) const {
        float theta=angle*(x-.5f);
        float sx=(x-.5f)*width,sz=-distance;
        if(angle>0){
            sx=width/angle*sinf(theta);
            sz+=width/angle*(1-cosf(theta));
        }
        auto q=quat(anchor.orientation);
        auto local=XMVectorSet(sx,offset+(.5f-y)*width/aspect,sz,0);
        layer.pose.position=xyz(vec(anchor.position)+XMVector3Rotate(local,q));
        layer.pose.orientation=rotation(XMQuaternionMultiply(XMQuaternionRotationRollPitchYaw(0,-theta,0),q));
        layer.space=space;
        layer.layerFlags=XR_COMPOSITION_LAYER_BLEND_TEXTURE_SOURCE_ALPHA_BIT |
                         XR_COMPOSITION_LAYER_UNPREMULTIPLIED_ALPHA_BIT;
        layer.subImage={texture,{{0,0},{64,64}},0};
        float side=std::clamp(width*.014f,.012f,.048f)*(down?.74f:1.f);
        layer.size={side,side};
    }
};
// Thumbstick navigation depends on action values only, never aim tracking.
struct PageTurn {
    bool latched[2]{};
    int poll(const XrVector2f (&sticks)[2],bool enabled){
        int result=0;
        for(int i=0;i<2;i++){
            auto s=sticks[i];
            float axis=fabsf(s.x)>fabsf(s.y)?s.x:s.y;
            if(fabsf(axis)<.26f) latched[i]=false;
            if(latched[i] || fabsf(axis)<.55f) continue;
            latched[i]=true;
            if(enabled && !result) result=axis<0?1:-1;
        }
        return result;
    }
};
struct Click {
    int owner=-1;
    bool last[2]{};
    // Retain the initiating hand during drag. Do not turn a held button
    // into a new click when a ray re-enters the panel or a grip is released.
    int poll(bool left,bool right,const Dot* dots,bool blocked){
        bool down[]={left,right};
        if(blocked || (owner>=0 && !down[owner])) owner=-1;
        for(int i=0;i<2;i++){
            if(!blocked && owner<0 && dots[i].visible && down[i] && !last[i]) owner=i;
            last[i]=down[i];
        }
        return owner;
    }
};
}
