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
    XrPosef initial{},hand{};
    void begin(int i,XrPosef anchor,XrPosef pose){
        owner=i;initial=anchor;hand=pose;
    }
    void update(XrPosef pose,XrVector2f stick,float dt,XrPosef& anchor,float& width,float& distance){
        auto goal=relative(initial,hand,pose);
        auto delta=vec(goal.position)-vec(anchor.position);
        auto a=quat(anchor.orientation),b=quat(goal.orientation);
        float metres=XMVectorGetX(XMVector3Length(delta));
        float radians=2*acosf(std::min(1.f,fabsf(XMVectorGetX(XMQuaternionDot(a,b)))));
        // Smooth tremor at rest but let deliberate motion catch up quickly.
        auto blend=[&](float error,float band){
            if(damping<=0) return 1.f;
            float speed=std::clamp((error-band*damping)/(band*14),0.f,1.f);
            float hz=1.1f+17.f*(1-damping)*(1-damping)+speed*23.f;
            float gain=std::max(0.f,1-band*damping/std::max(error,.000001f));
            return gain*(1-expf(-6.2831853f*hz*dt));
        };
        anchor.position=xyz(vec(anchor.position)+delta*blend(metres,.005f));
        anchor.orientation=rotation(XMQuaternionNormalize(XMQuaternionSlerp(a,b,blend(radians,.009f))));
        float x=axis(stick.x),y=axis(stick.y);
        if(fabsf(x)>fabsf(y)) width=std::clamp(width*expf(dt*x*.85f),.6f,4.5f);
        else distance=std::clamp(distance+dt*y*1.3f,.6f,4.f);
    }
};
struct Dot {
    float x=.5f,y=.5f;
    bool visible=false;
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
