#define NOMINMAX
#define XR_USE_PLATFORM_WIN32
#define XR_USE_GRAPHICS_API_D3D11
#include <windows.h>
#include <d3d11.h>
#include <xinput.h>
#include <openxr/openxr.h>
#include <openxr/openxr_platform.h>
#include "pages.h"
#include "client.h"
#include "interaction.h"
#include <array>
#include "refresh.h"
#include "capture.h"
#include "color.h"
#include "splat.h"
#include <fstream>

void check(XrResult result,const char* call) {
    if(XR_FAILED(result)) throw std::runtime_error(std::string(call)+" ("+std::to_string(result)+")");
}
#define XR(call) check(call,#call)

struct Reader {
    SplatPass splats;
    ComPtr<ID3D11RenderTargetView> flowTarget;
    ComPtr<ID3D11ShaderResourceView> flowView;
    float lastSceneView[2][12]{};
    bool gsFailed=false, directPage=false;
    void drawScene(int i,const float* data){
        if(!flowTarget){
            D3D11_TEXTURE2D_DESC t{};
            t.Width=t.Height=SplatPass::side;
            t.MipLevels=t.ArraySize=t.SampleDesc.Count=1;
            t.Format=DXGI_FORMAT_R16G16B16A16_FLOAT;
            t.BindFlags=D3D11_BIND_RENDER_TARGET|D3D11_BIND_SHADER_RESOURCE;
            ComPtr<ID3D11Texture2D> tex;
            checkHR(gpu->CreateTexture2D(&t,nullptr,&tex));
            checkHR(gpu->CreateShaderResourceView(tex.Get(),nullptr,&flowView));
            checkHR(gpu->CreateRenderTargetView(tex.Get(),nullptr,&flowTarget));
        }
        splats.draw(context.Get(),flowTarget.Get(),data);
        Bitmap reuse{};
        reuse.w=size.width;reuse.h=size.height;
        grade.flow=flowView.Get();
        try{upload(reuse,true,i?&rightSwap:nullptr,directPage,i?1.f:-1.f);}
        catch(...){grade.flow=nullptr;throw;}
        grade.flow=nullptr;
        memcpy(lastSceneView[i],data,sizeof(lastSceneView[i]));
    }
    Refresh refresh;
    Capture capture;
    DWORD parent=0;
    ColorPass grade;
    XrInstance instance{};
    XrSession session{};
    XrSpace space{},view{};
    XrSwapchain swap{},rightSwap{};
    XrExtent2Di rightSize{};
    bool stereo=false;
    std::vector<BYTE> testEye;
    bool compared=false;
    float trim=0;
    XrPosef neutral{{0,0,0,1},{}};
    void centerEyes(XrTime time,XrPosef fallback){
        using namespace DirectX;
        XrViewLocateInfo info{XR_TYPE_VIEW_LOCATE_INFO};
        info.displayTime=time;info.space=space;
        info.viewConfigurationType=XR_VIEW_CONFIGURATION_TYPE_PRIMARY_STEREO;
        XrViewState tracking{XR_TYPE_VIEW_STATE};
        XrView eyes[2]={{XR_TYPE_VIEW},{XR_TYPE_VIEW}};
        uint32_t count=0;
        neutral=fallback;
        if(XR_SUCCEEDED(xrLocateViews(session,&info,&tracking,2,&count,eyes)) &&
           count==2 && (tracking.viewStateFlags&3)==3){
            neutral.position=vr::xyz(XMVectorLerp(vr::vec(eyes[0].pose.position),vr::vec(eyes[1].pose.position),.5f));
            neutral.orientation=vr::rotation(XMQuaternionSlerp(vr::quat(eyes[0].pose.orientation),
                                                               vr::quat(eyes[1].pose.orientation),.5f));
        }
        anchor=neutral;
        anchor.orientation=vr::rotation(XMQuaternionMultiply(XMQuaternionRotationRollPitchYaw(XMConvertToRadians(trim),0,0),vr::quat(neutral.orientation)));
    }
    XrActionSet controls{};
    XrSpace aimSpace[2]{},gripSpace[2]{};
    XrAction gripPose[2]{};
    XrAction leftAim{},leftTrigger{},grip[2]{};
    vr::Dot dots[2];
    bool diagnostic=false;
    XrAction aim{},leftClick{},menu{},stick{},move{},curve{},reset{},quit{},ratio{},selectAction{};
    ComPtr<ID3D11Device> gpu;
    ComPtr<ID3D11DeviceContext> context;
    float pixelsPerRad=1200;
    UINT maxW=8192,maxH=8192;
    int64_t format=DXGI_FORMAT_R8G8B8A8_UNORM_SRGB;
    bool cylinder=false,plus=false,filter=false;
    XrExtent2Di size{};
    XrPosef anchor{{0,0,0,1},{}};
    ~Reader(){
        if(instance) xrDestroyInstance(instance);
    }
    void init(){
        uint32_t n;
        XR(xrEnumerateInstanceExtensionProperties(nullptr,0,&n,nullptr));
        std::vector<XrExtensionProperties> extensions(n,{XR_TYPE_EXTENSION_PROPERTIES});
        XR(xrEnumerateInstanceExtensionProperties(nullptr,n,&n,extensions.data()));
        std::vector<const char*> names={XR_KHR_D3D11_ENABLE_EXTENSION_NAME};
        auto enable=[&](const char* name){
            for(auto& e:extensions) if(!strcmp(name,e.extensionName)){names.push_back(name); return true;}
            return false;
        };
        cylinder=enable(XR_KHR_COMPOSITION_LAYER_CYLINDER_EXTENSION_NAME);
        plus=enable(XR_META_TOUCH_CONTROLLER_PLUS_EXTENSION_NAME);
        filter=enable(XR_FB_COMPOSITION_LAYER_SETTINGS_EXTENSION_NAME);
        refresh.enabled=enable(XR_FB_DISPLAY_REFRESH_RATE_EXTENSION_NAME);
        XrInstanceCreateInfo ci{XR_TYPE_INSTANCE_CREATE_INFO};
        strcpy_s(ci.applicationInfo.applicationName,"JHVR");
        ci.applicationInfo.apiVersion=XR_MAKE_VERSION(1,0,0);
        ci.enabledExtensionCount=UINT(names.size());
        ci.enabledExtensionNames=names.data();
        XR(xrCreateInstance(&ci,&instance));
        XrInstanceProperties runtime{XR_TYPE_INSTANCE_PROPERTIES};
        XR(xrGetInstanceProperties(instance,&runtime));
        std::cout<<runtime.runtimeName<<" cylinder="<<cylinder<<std::endl;
        XrSystemGetInfo si{XR_TYPE_SYSTEM_GET_INFO};
        si.formFactor=XR_FORM_FACTOR_HEAD_MOUNTED_DISPLAY;
        XrSystemId sys;
        auto result=xrGetSystem(instance,&si,&sys);
        if(result==XR_ERROR_FORM_FACTOR_UNAVAILABLE)
            throw std::runtime_error("未检测到头显，请先在 Quest 内连接 Virtual Desktop，再重试。");
        XR(result);
        XrSystemProperties props{XR_TYPE_SYSTEM_PROPERTIES};
        XR(xrGetSystemProperties(instance,sys,&props));
        maxW=std::min(maxW,props.graphicsProperties.maxSwapchainImageWidth);
        maxH=std::min(maxH,props.graphicsProperties.maxSwapchainImageHeight);
        XrViewConfigurationView views[2]={{XR_TYPE_VIEW_CONFIGURATION_VIEW},{XR_TYPE_VIEW_CONFIGURATION_VIEW}};
        uint32_t count=0;
        if(XR_SUCCEEDED(xrEnumerateViewConfigurationViews(instance,sys,
                XR_VIEW_CONFIGURATION_TYPE_PRIMARY_STEREO,2,&count,views)) && count==2)
            pixelsPerRad=std::clamp(views[0].recommendedImageRectWidth/1.85f,850.f,1800.f);
        PFN_xrGetD3D11GraphicsRequirementsKHR requirements{};
        XR(xrGetInstanceProcAddr(instance,"xrGetD3D11GraphicsRequirementsKHR",(PFN_xrVoidFunction*)&requirements));
        XrGraphicsRequirementsD3D11KHR req{XR_TYPE_GRAPHICS_REQUIREMENTS_D3D11_KHR};
        XR(requirements(instance,sys,&req));
        ComPtr<IDXGIFactory1> factory;
        checkHR(CreateDXGIFactory1(IID_PPV_ARGS(&factory)));
        ComPtr<IDXGIAdapter1> adapter;
        for(UINT i=0;;i++){
            checkHR(factory->EnumAdapters1(i,adapter.ReleaseAndGetAddressOf()));
            DXGI_ADAPTER_DESC1 desc{};
            checkHR(adapter->GetDesc1(&desc));
            if(!memcmp(&req.adapterLuid,&desc.AdapterLuid,sizeof(LUID))) break;
        }
        D3D_FEATURE_LEVEL level;
        checkHR(D3D11CreateDevice(adapter.Get(),D3D_DRIVER_TYPE_UNKNOWN,nullptr,D3D11_CREATE_DEVICE_BGRA_SUPPORT,nullptr,0,D3D11_SDK_VERSION,&gpu,&level,&context));
        if(level<req.minFeatureLevel) throw std::runtime_error("D3D feature level too low");
        XrGraphicsBindingD3D11KHR binding{XR_TYPE_GRAPHICS_BINDING_D3D11_KHR};
        binding.device=gpu.Get();
        XrSessionCreateInfo sc{XR_TYPE_SESSION_CREATE_INFO,&binding};
        sc.systemId=sys;
        XR(xrCreateSession(instance,&sc,&session));
        XrReferenceSpaceCreateInfo ref{XR_TYPE_REFERENCE_SPACE_CREATE_INFO};
        ref.poseInReferenceSpace.orientation.w=1;
        ref.referenceSpaceType=XR_REFERENCE_SPACE_TYPE_LOCAL;
        XR(xrCreateReferenceSpace(session,&ref,&space));
        ref.referenceSpaceType=XR_REFERENCE_SPACE_TYPE_VIEW;
        XR(xrCreateReferenceSpace(session,&ref,&view));
        XR(xrEnumerateSwapchainFormats(session,0,&n,nullptr));
        std::vector<int64_t> formats(n);
        XR(xrEnumerateSwapchainFormats(session,n,&n,formats.data()));
        if(std::find(formats.begin(),formats.end(),format)==formats.end()){
            format=DXGI_FORMAT_B8G8R8A8_UNORM_SRGB;
            if(std::find(formats.begin(),formats.end(),format)==formats.end()) throw std::runtime_error("No sRGB swapchain");
        }
        XrActionSetCreateInfo ac{XR_TYPE_ACTION_SET_CREATE_INFO};
        strcpy_s(ac.actionSetName,"reader");
        strcpy_s(ac.localizedActionSetName,"Reader");
        XR(xrCreateActionSet(instance,&ac,&controls));
        auto action=[&](XrAction& a,const char* name,XrActionType type){
            XrActionCreateInfo info{XR_TYPE_ACTION_CREATE_INFO};
            strcpy_s(info.actionName,name);
            strcpy_s(info.localizedActionName,name);
            info.actionType=type;
            XR(xrCreateAction(controls,&info,&a));
        };
        action(leftAim,"left_pointer",XR_ACTION_TYPE_POSE_INPUT);
        action(leftTrigger,"left_trigger",XR_ACTION_TYPE_FLOAT_INPUT);
        action(grip[0],"left_grip",XR_ACTION_TYPE_FLOAT_INPUT);
        action(grip[1],"right_grip",XR_ACTION_TYPE_FLOAT_INPUT);
        action(gripPose[0],"left_grip_pose",XR_ACTION_TYPE_POSE_INPUT);
        action(gripPose[1],"right_grip_pose",XR_ACTION_TYPE_POSE_INPUT);
        action(aim,"pointer",XR_ACTION_TYPE_POSE_INPUT);
        action(leftClick,"center",XR_ACTION_TYPE_BOOLEAN_INPUT);
        action(menu,"menu",XR_ACTION_TYPE_BOOLEAN_INPUT);
        action(stick,"page_zoom",XR_ACTION_TYPE_VECTOR2F_INPUT);
        action(move,"move",XR_ACTION_TYPE_VECTOR2F_INPUT);
        action(selectAction,"select",XR_ACTION_TYPE_FLOAT_INPUT);
        action(quit,"quit",XR_ACTION_TYPE_BOOLEAN_INPUT);
        action(ratio,"aspect",XR_ACTION_TYPE_BOOLEAN_INPUT);
        action(curve,"curve",XR_ACTION_TYPE_BOOLEAN_INPUT);
        action(reset,"reset",XR_ACTION_TYPE_BOOLEAN_INPUT);
        auto path=[&](const char* p){XrPath x; XR(xrStringToPath(instance,p,&x)); return x;};
        XrActionSuggestedBinding bindings[]={
            {gripPose[0],path("/user/hand/left/input/grip/pose")},
            {gripPose[1],path("/user/hand/right/input/grip/pose")},
            {leftAim,path("/user/hand/left/input/aim/pose")},
            {leftTrigger,path("/user/hand/left/input/trigger/value")},
            {grip[0],path("/user/hand/left/input/squeeze/value")},
            {grip[1],path("/user/hand/right/input/squeeze/value")},
            {aim,path("/user/hand/right/input/aim/pose")},
            {leftClick,path("/user/hand/left/input/thumbstick/click")},
            {menu,path("/user/hand/right/input/thumbstick/click")},
            {selectAction,path("/user/hand/right/input/trigger/value")},
            {move,path("/user/hand/left/input/thumbstick")},
            {quit,path("/user/hand/right/input/b/click")},
            {ratio,path("/user/hand/left/input/y/click")},
            {stick,path("/user/hand/right/input/thumbstick")},
            {curve,path("/user/hand/right/input/a/click")},
            {reset,path("/user/hand/left/input/x/click")}};
        XrInteractionProfileSuggestedBinding profile{XR_TYPE_INTERACTION_PROFILE_SUGGESTED_BINDING};
        profile.suggestedBindings=bindings;
        profile.countSuggestedBindings=UINT(std::size(bindings));
        auto suggest=[&](const char* p){
            profile.interactionProfile=path(p);
            auto result=xrSuggestInteractionProfileBindings(instance,&profile);
            std::cout<<"binding "<<p<<" "<<result<<std::endl;
            return XR_SUCCEEDED(result);
        };
        XrActionSuggestedBinding indexBindings[std::size(bindings)];
        std::copy(std::begin(bindings),std::end(bindings),indexBindings);
        for(auto& b:indexBindings){
            if(b.action==reset) b.binding=path("/user/hand/left/input/a/click");
            if(b.action==ratio) b.binding=path("/user/hand/left/input/b/click");
        }
        profile.suggestedBindings=indexBindings;
        bool ok=suggest("/interaction_profiles/valve/index_controller");
        profile.suggestedBindings=bindings;
        ok|=suggest("/interaction_profiles/oculus/touch_controller");
        if(plus) ok|=suggest("/interaction_profiles/meta/touch_controller_plus");
        if(!ok) throw std::runtime_error("No supported controller bindings");
        XrSessionActionSetsAttachInfo attach{XR_TYPE_SESSION_ACTION_SETS_ATTACH_INFO};
        attach.countActionSets=1;
        attach.actionSets=&controls;
        XR(xrAttachSessionActionSets(session,&attach));
        XrActionSpaceCreateInfo aimInfo{XR_TYPE_ACTION_SPACE_CREATE_INFO};
        aimInfo.action=aim;
        aimInfo.poseInActionSpace.orientation.w=1;
        XR(xrCreateActionSpace(session,&aimInfo,&aimSpace[1]));
        aimInfo.action=leftAim;
        XR(xrCreateActionSpace(session,&aimInfo,&aimSpace[0]));
        for(int i=0;i<2;i++){
            aimInfo.action=gripPose[i];
            XR(xrCreateActionSpace(session,&aimInfo,&gripSpace[i]));
        }
    }

    // Each hand intersects the same surface used by the compositor.
    bool pointAt(vr::Dot& dot,XrPosef hand,float width,float distance,float offset,float angle,float dt){
        using namespace DirectX;
        if(!size.width) return false;
        auto vec=[](XrVector3f p){return XMVectorSet(p.x,p.y,p.z,0);};
        auto quat=[](XrQuaternionf q){return XMVectorSet(q.x,q.y,q.z,q.w);};
        auto inv=XMQuaternionConjugate(quat(anchor.orientation));
        XMFLOAT3 o,d;
        XMStoreFloat3(&o,XMVector3Rotate(vec(hand.position)-vec(anchor.position),inv));
        XMStoreFloat3(&d,XMVector3Rotate(XMVector3Rotate(XMVectorSet(0,0,-1,0),quat(hand.orientation)),inv));
        if(d.z>=-.01f) return false;
        float t=(-distance-o.z)/d.z;
        float u=(o.x+t*d.x)/width;
        if(angle>0){
            float r=width/angle,z=o.z+distance-r;
            float a=d.x*d.x+d.z*d.z,b=o.x*d.x+z*d.z;
            float disc=b*b-a*(o.x*o.x+z*z-r*r);
            if(disc<0) return false;
            t=(-b+sqrtf(disc))/a;
            u=atan2f(o.x+t*d.x,-z-t*d.z)/angle;
        }
        float v=(offset-o.y-t*d.y)*size.width/(width*size.height);
        if(t<=0 || fabsf(u)>.5f || fabsf(v)>.5f) return false;
        dot.aim(u+.5f,v+.5f,float(size.width)/size.height,dt);
        return true;
    }

    #include "test_input.h"
    void makeDots(){
        for(int i=0;i<2;i++){
            Bitmap b{64,64};
            for(int y=0;y<64;y++) for(int x=0;x<64;x++){
                float radius=hypotf(x-31.5f,y-31.5f);
                BYTE alpha=BYTE(255*std::clamp(30.f-radius,0.f,1.f));
                BYTE red=i?255:20,green=i?155:218,blue=i?40:255;
                if(radius<10) red=green=blue=255;
                if(radius>23) red=green=blue=15;
                b.pixels.insert(b.pixels.end(),{red,green,blue,alpha});
            }
            upload(b,false,&dots[i].texture);
        }
    }

    void upload(Bitmap& b,bool live=false,XrSwapchain* target=nullptr,bool direct=false,float eye=0){
        auto& chain=target?*target:swap;
        auto& extent=eye>0?rightSize:size;
        if(!live && format==DXGI_FORMAT_B8G8R8A8_UNORM_SRGB)
            for(size_t i=0;i<b.pixels.size();i+=4) std::swap(b.pixels[i],b.pixels[i+2]);
        if(!live || !chain || extent.width!=int(b.w) || extent.height!=int(b.h)){
        if(chain) { XR(xrDestroySwapchain(chain)); chain=nullptr; }
        XrSwapchainCreateInfo ci{XR_TYPE_SWAPCHAIN_CREATE_INFO};
        ci.createFlags=live?0:XR_SWAPCHAIN_CREATE_STATIC_IMAGE_BIT;
        ci.usageFlags=XR_SWAPCHAIN_USAGE_SAMPLED_BIT|XR_SWAPCHAIN_USAGE_COLOR_ATTACHMENT_BIT;
        ci.format=format;
        ci.width=b.w; ci.height=b.h;
        ci.sampleCount=ci.faceCount=ci.arraySize=ci.mipCount=1;
        XR(xrCreateSwapchain(session,&ci,&chain));
        }
        uint32_t n,index;
        XR(xrEnumerateSwapchainImages(chain,0,&n,nullptr));
        std::vector<XrSwapchainImageD3D11KHR> images(n,{XR_TYPE_SWAPCHAIN_IMAGE_D3D11_KHR});
        XR(xrEnumerateSwapchainImages(chain,n,&n,(XrSwapchainImageBaseHeader*)images.data()));
        XR(xrAcquireSwapchainImage(chain,nullptr,&index));
        XrSwapchainImageWaitInfo wait{XR_TYPE_SWAPCHAIN_IMAGE_WAIT_INFO};
        wait.timeout=XR_INFINITE_DURATION;
        XR(xrWaitSwapchainImage(chain,&wait));
        if(live) grade.draw(gpu.Get(),context.Get(),images[index].texture,DXGI_FORMAT(format),b,
                            direct?capture.source.Get():nullptr,capture.crop,eye);
        else context->UpdateSubresource(images[index].texture,0,nullptr,b.pixels.data(),4*b.w,0);
        if(diagnostic && !compared && eye!=0){
            D3D11_TEXTURE2D_DESC desc{};
            images[index].texture->GetDesc(&desc);
            desc.BindFlags=desc.MiscFlags=0;
            desc.Usage=D3D11_USAGE_STAGING;
            desc.CPUAccessFlags=D3D11_CPU_ACCESS_READ;
            ComPtr<ID3D11Texture2D> staging;
            checkHR(gpu->CreateTexture2D(&desc,nullptr,&staging));
            context->CopyResource(staging.Get(),images[index].texture);
            D3D11_MAPPED_SUBRESOURCE mapped{};
            checkHR(context->Map(staging.Get(),0,D3D11_MAP_READ,0,&mapped));
            testEye.resize(b.w*b.h*4);
            unsigned diff=0;
            for(UINT y=0;y<b.h;y++){
                BYTE* row=static_cast<BYTE*>(mapped.pData)+y*mapped.RowPitch;
                BYTE* first=testEye.data()+y*b.w*4;
                if(eye<0) memcpy(first,row,b.w*4);
                else for(UINT x=0;x<b.w;x++) if(memcmp(first+4*x,row+4*x,3)) diff++;
            }
            context->Unmap(staging.Get(),0);
            if(eye>0){compared=true;std::cout<<"stereo_pixels "<<diff<<std::endl;}
        }
        context->Flush();
        XR(xrReleaseSwapchainImage(chain,nullptr));
        if(!target || eye>0) extent={int(b.w),int(b.h)};
    }
    void presentPage(Bitmap& b,bool direct){
        directPage=direct;
        if(splats.points)splats.dirty=true;
        stereo=grade.strength>0 && grade.depth.Get();
        upload(b,true,nullptr,direct,stereo?-1.f:0.f);
        if(stereo) upload(b,true,&rightSwap,direct,1.f);
        else if(rightSwap){XR(xrDestroySwapchain(rightSwap));rightSwap=nullptr;}
    }

    void run(const Pages& pages,int page,bool smoke){
        const bool live=pages.empty();
        auto client=std::make_shared<ClientPipe>();
        Bitmap screen;
        vr::SceneCamera camera;
        bool direct=false,motion=false,panel=false;
        ULONGLONG lastCapture=GetTickCount64(),statsTime=lastCapture;
        ULONGLONG lastSignal=lastCapture,stillDue=lastCapture;
        int frames=0,updates=0;
        XrTime lastSplat=0;
        int sceneStride=1;
        if(live){
            makeDots();
            grade.init(gpu.Get());
            direct=capture.start(gpu.Get(),parent);
            std::thread([client]{client->listen();}).detach();
            std::cout<<(direct?"gpu ":"frame ")<<std::min(maxW,maxH)<<std::endl;
        }
        bool running=false,focused=false,recenter=true,curved=false;
        float width=live?2.25f:1.25f,distance=1.5f,offset=0;
        const float ratios[]={0,2.f/3,3.f/4,4.f/3,16.f/9,21.f/9};
        int preset=0;
        float angle=1.2f;
        int previous=0,requested=-1;
        std::future<Bitmap> pending;
        XrTime prevDisplay=0;
        ULONGLONG last=GetTickCount64();
        auto deadline=last+8000;
        int submitted=0;
        UINT centerRequest=0;
        ULONGLONG settle=0,lastStatus=0;
        vr::Grab grab;
        vr::Click click;
        vr::PageTurn pageTurn;
        UINT configWidth=0,configDistance=0,configLift=2000;
        bool held[2]{},squeezed[2]{};
        int pointerFrames=0;
        XrTime sampleStart=0;
        bool ready=false,soft=true,ray=true;
        bool physicalGrip=false;
        ULONGLONG adjust=0,nextPadCheck=0;
        std::cout<<"Left/Right: page | Up/Down: size | W/S: distance | I/K: height | C: curve | R: reset | Esc: exit\n";
        for(;;){
            if(smoke && GetTickCount64()>deadline) throw std::runtime_error("No renderable frames within 8 seconds");
            XrEventDataBuffer event{XR_TYPE_EVENT_DATA_BUFFER};
            while(xrPollEvent(instance,&event)==XR_SUCCESS){
                if(event.type==XR_TYPE_EVENT_DATA_REFERENCE_SPACE_CHANGE_PENDING) recenter=true;
                if(event.type==XR_TYPE_EVENT_DATA_INSTANCE_LOSS_PENDING) return;
                if(event.type==XR_TYPE_EVENT_DATA_SESSION_STATE_CHANGED){
                    auto state=((XrEventDataSessionStateChanged*)&event)->state;
                    focused=state==XR_SESSION_STATE_FOCUSED;
                    if(live) std::cout<<"focus "<<int(focused)<<std::endl;
                    if(focused && !ready){settle=GetTickCount64()+1400;ready=true;}
                    if(state==XR_SESSION_STATE_READY){
                        XrSessionBeginInfo begin{XR_TYPE_SESSION_BEGIN_INFO};
                        begin.primaryViewConfigurationType=XR_VIEW_CONFIGURATION_TYPE_PRIMARY_STEREO;
                        XR(xrBeginSession(session,&begin));
                        refresh.request(instance,session);
                        running=true;
                    }
                    if(state==XR_SESSION_STATE_STOPPING){XR(xrEndSession(session));running=false;}
                    if(state==XR_SESSION_STATE_EXITING || state==XR_SESSION_STATE_LOSS_PENDING) return;
                }
                event={XR_TYPE_EVENT_DATA_BUFFER};
            }
            auto key=[](int k){return (GetAsyncKeyState(k)&0x8000)!=0;};
            if(!live && key(VK_ESCAPE)) return;
            if(!running){Sleep(25);continue;}
            XrFrameState frame{XR_TYPE_FRAME_STATE};
            XR(xrWaitFrame(session,nullptr,&frame));
            XR(xrBeginFrame(session,nullptr));
            auto now=GetTickCount64();
            float dt=std::clamp(float(prevDisplay && frame.predictedDisplayTime>prevDisplay ?
                frame.predictedDisplayTime-prevDisplay : frame.predictedDisplayPeriod)*1e-9f,.001f,.05f);
            prevDisplay=frame.predictedDisplayTime;
            last=now;
            if(focused){
                XrActiveActionSet active{controls,XR_NULL_PATH};
                XrActionsSyncInfo sync{XR_TYPE_ACTIONS_SYNC_INFO};
                sync.countActiveActionSets=1;
                sync.activeActionSets=&active;
                XR(xrSyncActions(session,&sync));
                XrActionStateGetInfo query{XR_TYPE_ACTION_STATE_GET_INFO};
                query.action=stick;
                XrActionStateVector2f axis{XR_TYPE_ACTION_STATE_VECTOR2F};
                XR(xrGetActionStateVector2f(session,&query,&axis));
                XrActionStateVector2f left{XR_TYPE_ACTION_STATE_VECTOR2F};
                query.action=move;
                XR(xrGetActionStateVector2f(session,&query,&left));
                auto pressed=[&](XrAction a){
                    query.action=a;
                    XrActionStateBoolean b{XR_TYPE_ACTION_STATE_BOOLEAN};
                    XR(xrGetActionStateBoolean(session,&query,&b));
                    return b.isActive && b.currentState;
                };
                XINPUT_STATE pad{};
                if(now>=nextPadCheck && XInputGetState(0,&pad)!=ERROR_SUCCESS)
                    nextPadCheck=now+1000;
                auto& g=pad.Gamepad;
                auto button=[&](int mask){return (g.wButtons&mask)!=0;};
                auto v=axis.currentState;
                if(live){
                    auto analog=[&](XrAction action){
                        query.action=action;
                        XrActionStateFloat state{XR_TYPE_ACTION_STATE_FLOAT};
                        XR(xrGetActionStateFloat(session,&query,&state));
                        return state;
                    };
                    const auto triggers=std::array{analog(leftTrigger),analog(selectAction)};
                    XrVector2f sticks[]={left.isActive?left.currentState:XrVector2f{},axis.isActive?v:XrVector2f{}};
                    XrSpaceLocation poses[2]={{XR_TYPE_SPACE_LOCATION},{XR_TYPE_SPACE_LOCATION}};
                    bool valid[2]{},confirm[2]={pressed(reset),pressed(curve)};
                    int before=grab.owner;
                    for(int i=0;i<2;i++){
                        valid[i]=XR_SUCCEEDED(xrLocateSpace(aimSpace[i],space,frame.predictedDisplayTime,&poses[i])) &&
                                 (poses[i].locationFlags&3)==3;
                        auto squeeze=analog(grip[i]);
                        bool down=squeeze.isActive && squeeze.currentState>(squeezed[i]?.28f:.62f);
                        // Use the grip reference for dragging, not the pointer ray.
                        // Lock the coordinate system until release, even on a tracking dropout.
                        if(down && (grab.owner==i || (grab.owner<0 && click.owner<0 && !recenter))){
                            XrSpaceLocation loc{XR_TYPE_SPACE_LOCATION};
                            bool tracked=XR_SUCCEEDED(xrLocateSpace(gripSpace[i],space,frame.predictedDisplayTime,&loc))
                                && (loc.locationFlags&3)==3;
                            if(grab.owner<0 && !squeezed[i] && (tracked || valid[i])){
                                physicalGrip=tracked;
                                grab.begin(i,anchor,tracked?loc.pose:poses[i].pose);
                                settle=0;
                            }
                            if(grab.owner==i){
                                if(!(physicalGrip?tracked:valid[i]))grab.lost=true;
                                else {
                                    auto p=physicalGrip?loc.pose:poses[i].pose;
                                    if(grab.lost)grab.begin(i,anchor,p);
                                    grab.update(p,sticks[i],dt,anchor,width,distance);
                                }
                            }
                        }else if(grab.owner==i)grab.owner=-1;
                        squeezed[i]=down;
                        held[i]=triggers[i].isActive && triggers[i].currentState>(held[i]?.23f:.49f);
                        confirm[i]|=held[i];
                    }
                    if(before!=grab.owner) std::cout<<"grabbing "<<(grab.owner>=0)<<std::endl;
                    if(before>=0 && grab.owner<0){
                        std::cout<<"geometry "<<width<<" "<<distance<<std::endl;
                        if(direct)stillDue=now+90;
                    }
                    bool blocked=grab.owner>=0 || recenter;
                    for(int i=0;i<2;i++){
                        dots[i].visible=ray && !blocked && valid[i] &&
                            pointAt(dots[i],poses[i].pose,width,distance,offset,curved?angle:0,dt);
                    }
                    if(now-lastStatus>1000){
                        lastStatus=now;
                        std::cout<<"hands "<<triggers[0].isActive<<" "<<triggers[1].isActive<<" "
                                 <<(dots[0].visible||dots[1].visible)<<" "<<cylinder<<std::endl;
                    }
                    int prevOwner=click.owner;
                    int owner=click.poll(confirm[0],confirm[1],dots,blocked);
                    int wheelHand=fabsf(sticks[0].y)>fabsf(sticks[1].y)?0:1;
                    if(!ray) wheelHand=1;
                    bool reading=(client->config[7]&8)!=0;
                    bool wheel=!reading && !blocked && fabsf(sticks[wheelHand].y)>.2f && (!ray || dots[wheelHand].visible);
                    int src=owner>=0?owner:prevOwner>=0?prevOwner:wheel?wheelHand:-1;
                    if(src>=0 && dots[src].visible){
                        client->x=dots[src].x;client->y=dots[src].y;
                    }
                    bool ok=owner>=0 || (!ray && (confirm[0]||confirm[1])) || button(XINPUT_GAMEPAD_A);
                    int bits=(!blocked && ok)
                        | ((pressed(quit)||pressed(ratio)||button(XINPUT_GAMEPAD_B))<<1)
                        | (button(XINPUT_GAMEPAD_X)<<2)
                        | (button(XINPUT_GAMEPAD_START)<<4)
                        | ((button(XINPUT_GAMEPAD_LEFT_THUMB)||pressed(leftClick))<<5)
                        | ((button(XINPUT_GAMEPAD_RIGHT_THUMB)||pressed(menu))<<6);
                    int tap=bits&~client->previous;
                    int turn=pageTurn.poll(sticks,reading && !blocked && !squeezed[0] && !squeezed[1] && !(bits&96));
                    if(turn) std::cout<<(turn>0?"turn next":"turn prev")<<std::endl;
                    client->control(!reading && !ray && !blocked?sticks[0]:XrVector2f{},wheel?sticks[wheelHand]:XrVector2f{},g,dt,bits,owner>=0);
                    if(!blocked && (!ray || (!dots[0].visible && !dots[1].visible && pad.dwPacketNumber))){
                        dots[1].x=client->x; dots[1].y=client->y; dots[1].visible=true;
                    }
                    if(tap&(16|64)) client->lastClick=0;
                    if(client->singleDue(now)) std::cout<<"settings"<<std::endl;
                    if((tap&16) || ((tap&32) && client->doubleClick(now))){
                        if(grab.owner>=0)std::cout<<"grabbing 0"<<std::endl;
                        grab.owner=-1;recenter=true;settle=0;offset=0;
                        std::cout<<"centered"<<std::endl;
                    }
                    float change=(g.bRightTrigger-g.bLeftTrigger)/255.f;
                    int depth=button(XINPUT_GAMEPAD_DPAD_DOWN)-button(XINPUT_GAMEPAD_DPAD_UP);
                    if(now>=adjust && (fabs(change)>.12f || depth)){
                        std::cout<<"adjust "<<change*.055f<<" "<<depth*.04f<<std::endl;
                        adjust=now+55;
                    }
                }else{
                if(!smoke && (button(XINPUT_GAMEPAD_B)||pressed(quit))) return;
                auto m=left.currentState;
                if(fabs(m.x)>.35f) distance=std::clamp(distance+dt*m.x,.4f,5.f);
                if(fabs(m.y)>.35f) offset=std::clamp(offset+dt*m.y,-4.f,4.f);
                angle=std::clamp(angle+dt*(key(VK_OEM_6)-key(VK_OEM_4)),.2f,2.8f);
                int bits=(key(VK_LEFT)||button(XINPUT_GAMEPAD_LEFT_SHOULDER)||v.x<-.7f)
                    | ((key(VK_RIGHT)||button(XINPUT_GAMEPAD_RIGHT_SHOULDER)||v.x>.7f)<<1)
                    | ((key('C')||button(XINPUT_GAMEPAD_A)||pressed(curve))<<2)
                    | ((key('R')||button(XINPUT_GAMEPAD_Y)||pressed(reset))<<3)
                    | ((key('P')||button(XINPUT_GAMEPAD_X)||pressed(ratio))<<4);
                int tap=bits&~previous;
                previous=bits;
                page=std::clamp(page+!!(tap&2)-!!(tap&1),0,int(pages.size())-1);
                if((tap&4)&&cylinder) curved=!curved;
                if(tap&8){recenter=true;width=1.25f;distance=1.5f;offset=0;angle=1.2f;preset=0;}
                if(tap&16) preset=(preset+1)%std::size(ratios);
                width=std::clamp(width+dt*(key(VK_UP)-key(VK_DOWN)+(g.bRightTrigger-g.bLeftTrigger)/255.f+
                    (fabs(v.y)>.35f?v.y:0)),.3f,4.f);
                distance=std::clamp(distance+dt*(key('S')-key('W')+button(XINPUT_GAMEPAD_DPAD_DOWN)-button(XINPUT_GAMEPAD_DPAD_UP)),.4f,5.f);
                offset=std::clamp(offset+dt*(key('I')-key('K')+(abs(g.sThumbLY)>8000?g.sThumbLY/32768.f:0)), -4.f,4.f);
            }
            }else if(live){
                dots[0].visible=dots[1].visible=false;
                grab.owner=click.owner=-1;
                client->lastClick=0;
                if(client->previous) client->control({},{},{},0,0);
            }
            // Recompute on resize, not from noisy per-frame head tracking.
            auto updateFilter=[&](){
                grade.angularPixel=soft?distance/(width*pixelsPerRad):0.f;
            };
            // Reproject the existing layer every XR frame during a grab.
            // Leave image upload and depth changes in the latest-frame mailbox.
            if(live && grab.owner<0 && client->take(screen)){
                auto c=client->config;
                // An in-flight desktop frame must never undo a hand movement.
                if(grab.owner<0){
                    if(c[2]!=configWidth) width=std::clamp(c[2]*.001f,.6f,4.5f);
                    if(c[3]!=configDistance) distance=std::clamp(c[3]*.001f,.6f,4.f);
                    configWidth=c[2];configDistance=c[3];
                }
                angle=std::clamp(c[4]*.001f,.01f,2.8f);
                curved=cylinder && c[4]>0;
                if(configLift!=c[5]){
                    configLift=c[5];offset=std::clamp(c[5]*.001f-2.f,-1.5f,1.5f);
                }
                if(centerRequest!=c[6]){centerRequest=c[6];recenter=true;settle=0;offset=0;grab.owner=-1;}
                soft=c[7]&1;ray=c[7]&2;
                grade.cooling=float((c[7]>>4)&15)/15.f;
                updateFilter();
                bool wasPanel=panel;
                panel=(c[7]&65536)!=0;
                if(wasPanel!=panel){motion=false;lastSignal=0;stillDue=now+40;}
                grab.damping=std::clamp(float((c[7]>>8)&255)/100.f,0.f,1.f);
                for(int i=0;i<4;i++) grade.levels[i]=std::clamp(c[8+i]*.001f,0.f,2.f);
                float calibration=0,newStrength=0;
                memcpy(&calibration,c+18,4);
                if(calibration!=trim){trim=std::clamp(calibration,-10.f,10.f);recenter=true;offset=0;}
                memcpy(grade.page,c+12,16);
                memcpy(&newStrength,c+16,4);
                bool depthChange=!client->map.empty() || newStrength!=grade.strength;
                if(!client->map.empty()){
                    grade.setDepth(gpu.Get(),client->map.data(),client->map.size()>=840*840?840:518);
                    try{
                        bool hasScene=client->map.size()==840*840+SplatPass::count*32;
                        splats.load(gpu.Get(),hasScene && !gsFailed ? client->map.data()+840*840 : nullptr);
                        if(hasScene) std::cout<<"scene "<<(splats.points ? "ready":"fallback")<<std::endl;
                    }catch(const std::exception&){gsFailed=true;std::cout<<"scene fallback"<<std::endl;}
                }
                grade.strength=std::clamp(newStrength,0.f,1.f);
                // Request a high-resolution snapshot promptly on reading pages.
                // Browsing and settings keep their own motion thresholds.
                const bool pageView=(c[7]&8)!=0;
                if(depthChange) stillDue=now+(pageView?90:250);
                if(panel){grade.strength=0;grade.levels[3]=0;}
                if(c[7]&4){
                    if(panel){
                        // Keep one supersampled source for settings, even when the
                        // underlying Flutter window changes between two stills.
                        if(!stillDue || stillDue>now+80)stillDue=now+40;
                    }else {
                        lastSignal=now;
                        // A final Flutter paint (e.g. SR completion) can arrive
                        // after WGC has stopped producing fresh frames.
                        if(pageView && !stillDue)stillDue=now+90;
                    }
                }else{
                    if(!direct || !motion){
                        presentPage(screen,false);
                        updates++;
                        stillDue=0;
                    }
                    if(!direct) std::cout<<"frame "<<std::min(maxW,maxH)<<std::endl;
                }
            }
            if(live && soft && grab.owner<0 && grade.angularPixel>0 &&
               fabs(distance/(width*pixelsPerRad)-grade.angularPixel)>grade.angularPixel*.03f){
                updateFilter();
                if(direct) stillDue=now+120;
            }
            if(direct && screen.w && grab.owner<0){
                try {
                    bool fresh=capture.poll(gpu.Get(),context.Get(),float(screen.w)/screen.h);
                    if(fresh) lastCapture=now;
                    const bool readingPage=(client->config[7]&8)!=0;
                    const ULONGLONG settleMs=readingPage?85:240;
                    motion=!panel && now-lastSignal<settleMs && now-lastCapture<settleMs;
                    if(fresh && motion && grab.owner<0){
                            presentPage(screen,true);
                        updates++;
                        stillDue=now+(readingPage?90:250);
                    }
                    // WGC normally stops producing frames when a window is idle.
                    if(grab.owner<0 && !motion && stillDue && now>=stillDue){
                        std::cout<<"still "<<std::min(maxW,maxH)<<std::endl;
                        stillDue=panel?0:now+1500;
                    }
                    if(!capture.w && now-lastCapture>2200) throw std::runtime_error("No initial GPU frame");
                }catch(...){
                    capture.stop();direct=false;
                    std::cout<<"frame "<<std::min(maxW,maxH)<<std::endl;
                }
            }
            if((recenter || (live && (!ready || now<settle))) && frame.shouldRender){
                XrSpaceLocation loc{XR_TYPE_SPACE_LOCATION};
                XR(xrLocateSpace(view,space,frame.predictedDisplayTime,&loc));
                if((loc.locationFlags&3)==3){centerEyes(frame.predictedDisplayTime,loc.pose);recenter=false;}
            }

            if(!live && !pending.valid() && page!=requested){
                requested=page;
                pending=std::async(std::launch::async,decode,pages[page],maxW,maxH);
            }
            if(pending.valid() && pending.wait_for(std::chrono::seconds(0))==std::future_status::ready){
                Bitmap b;
                try{b=pending.get();}
                catch(const std::exception& e){
                    std::cout<<"Page "<<requested+1<<" decode failed: "<<e.what()<<std::endl;
                    if(swap){XR(xrDestroySwapchain(swap));swap=nullptr;}
                }
                if(requested==page && b.w){
                    upload(b);
                    std::cout<<page+1<<"/"<<pages.size()<<"  "<<b.w<<"x"<<b.h<<std::endl;
                }
            }
            XrFrameEndInfo end{XR_TYPE_FRAME_END_INFO};
            end.displayTime=frame.predictedDisplayTime;
            end.environmentBlendMode=XR_ENVIRONMENT_BLEND_MODE_OPAQUE;
            XrCompositionLayerQuad quad{XR_TYPE_COMPOSITION_LAYER_QUAD};
            XrCompositionLayerCylinderKHR arc{XR_TYPE_COMPOSITION_LAYER_CYLINDER_KHR};
            const XrCompositionLayerBaseHeader* layers[6]{};
            XrCompositionLayerQuad rightQuad{};
            XrCompositionLayerCylinderKHR rightArc{};
            XrCompositionLayerQuad cursors[2]={{XR_TYPE_COMPOSITION_LAYER_QUAD},{XR_TYPE_COMPOSITION_LAYER_QUAD}};
            XrCompositionLayerSettingsFB quality{XR_TYPE_COMPOSITION_LAYER_SETTINGS_FB};
            if(filter && soft){
                quality.layerFlags=XR_COMPOSITION_LAYER_SETTINGS_QUALITY_SUPER_SAMPLING_BIT_FB;
                quad.next=arc.next=&quality;
            }
            if(frame.shouldRender && swap && !recenter){
                float aspect=float(size.width)/size.height;
                // Cylinder origin is its axis. Keep the page midpoint at the same depth.
                float visibleWidth=preset?width*std::min(1.f,aspect/ratios[preset]):width;
                float z=curved?width/angle-distance:-distance;
                auto pose=anchor;
                auto q=pose.orientation;
                pose.position.x+=2*((q.x*q.y-q.w*q.z)*offset+(q.x*q.z+q.w*q.y)*z);
                pose.position.y+=(1-2*(q.x*q.x+q.z*q.z))*offset+2*(q.y*q.z-q.w*q.x)*z;
                pose.position.z+=2*(q.y*q.z+q.w*q.x)*offset+(1-2*(q.x*q.x+q.y*q.y))*z;
                quad.space=arc.space=space;
                quad.pose=arc.pose=pose;
                quad.subImage=arc.subImage={swap,{{0,0},size},0};
                quad.size={visibleWidth,visibleWidth/aspect};
                arc.radius=width/angle;
                arc.centralAngle=visibleWidth/arc.radius;
                arc.aspectRatio=aspect;
                layers[0]=curved?(XrCompositionLayerBaseHeader*)&arc:(XrCompositionLayerBaseHeader*)&quad;
                end.layerCount=1;
                end.layers=layers;
                if(stereo && live){
                    quad.eyeVisibility=arc.eyeVisibility=XR_EYE_VISIBILITY_LEFT;
                    rightQuad=quad;rightArc=arc;
                    rightQuad.eyeVisibility=rightArc.eyeVisibility=XR_EYE_VISIBILITY_RIGHT;
                    rightQuad.subImage.swapchain=rightArc.subImage.swapchain=rightSwap;
                    layers[end.layerCount++]=curved?(XrCompositionLayerBaseHeader*)&rightArc:(XrCompositionLayerBaseHeader*)&rightQuad;
                }
                if(live && stereo && grade.strength>0 && splats.points && !gsFailed && grab.owner<0 && !motion && !directPage && grade.still){
                    XrViewLocateInfo info{XR_TYPE_VIEW_LOCATE_INFO};
                    info.displayTime=frame.predictedDisplayTime;info.space=space;
                    info.viewConfigurationType=XR_VIEW_CONFIGURATION_TYPE_PRIMARY_STEREO;
                    XrViewState state{XR_TYPE_VIEW_STATE};
                    XrView eyes[2]={{XR_TYPE_VIEW},{XR_TYPE_VIEW}};
                    uint32_t n=0;
                    if(XR_SUCCEEDED(xrLocateViews(session,&info,&state,2,&n,eyes)) && n==2 &&
                       (state.viewStateFlags&XR_VIEW_STATE_POSITION_VALID_BIT)){
                        try{
                            using namespace DirectX;
                            XrVector3f local[2];
                            for(int i=0;i<2;i++)local[i]=vr::xyz(XMVector3Rotate(
                                vr::vec(eyes[i].pose.position)-vr::vec(anchor.position),
                                XMQuaternionConjugate(vr::quat(anchor.orientation))));
                            camera.update(local[0],local[1],dt,!lastSplat || frame.predictedDisplayTime-lastSplat>1000000000 && splats.dirty);
                            float data[2][12]{};
                            bool change=false;
                            for(int i=0;i<2;i++){
                                auto eye=camera.eye(i);
                                float next[12]={grade.page[0],grade.page[1],grade.page[2],grade.page[3],
                                    std::clamp(eye.x,-.20f,.20f),std::clamp(offset-eye.y,-.20f,.20f),std::clamp(eye.z,-.25f,.25f),
                                    grade.strength,visibleWidth,visibleWidth/aspect,distance,0};
                                memcpy(data[i],next,sizeof(next));
                                for(int j=0;j<12;j++)change|=fabsf(lastSceneView[i][j]-next[j])>((j>=4 && j<=6)?.0003f:.00001f);
                            }
                            if(splats.dirty || ((change || diagnostic) && frame.predictedDisplayTime-lastSplat>=
                                frame.predictedDisplayPeriod*sceneStride-100000)){
                                for(int i=0;i<2;i++)drawScene(i,data[i]);
                                lastSplat=frame.predictedDisplayTime;
                            }
                            splats.dirty=false;
                        }catch(const std::exception&){gsFailed=true;std::cout<<"scene fallback"<<std::endl;}
                    }
                }
                if(live) for(int i=0;i<2;i++){
                    if(diagnostic){
                        dots[i].visible=true;
                        dots[i].x=.5f+(i?1:-1)*(.2f+.08f*sinf(pointerFrames*.06f));
                    }
                    if(!dots[i].visible) continue;
                    dots[i].place(cursors[i],space,anchor,width,aspect,distance,offset,curved?angle:0,click.owner==i);
                    layers[end.layerCount++]=(XrCompositionLayerBaseHeader*)&cursors[i];
                }
            }
            XR(xrEndFrame(session,&end));
            if(live && end.layerCount) frames++;
            if(live && now-statsTime>=1500){
                // VDXR can advertise 144 Hz while pacing xrWaitFrame at 72 Hz.
                float advertised=0;
                if(refresh.current)refresh.current(session,&advertised);
                float hz=frame.predictedDisplayPeriod>0?1e9f/float(frame.predictedDisplayPeriod):advertised;
                float scale=1000.f/float(now-statsTime);
                if(splats.points && hz>0){
                    if(frames*scale<hz*.94f)sceneStride=std::min(3,sceneStride+1);
                    else if(frames*scale>hz*.985f)sceneStride=std::max(1,sceneStride-1);
                }
                std::cout<<"stats "<<int(hz+.5f)<<" "<<int(frames*scale+.5f)<<" "
                         <<int(updates*scale+.5f)<<" "<<direct<<" "<<motion<<" "<<capture.w<<" "<<capture.h<<" "<<int(advertised+.5f)<<std::endl;
                statsTime=now;updates=frames=0;
            }
            if(diagnostic && end.layerCount>=(stereo?4u:3u)){
                if(stereo && !pointerFrames) std::cout<<"stereo "<<(curved?"arc":"quad")<<std::endl;
                if(!sampleStart) sampleStart=frame.predictedDisplayTime;
                pointerFrames++;
                if(frame.predictedDisplayTime-sampleStart>=1000000000){
                    std::cout<<"layers "<<end.layerCount<<" stride "<<sceneStride<<" cursor_frames "<<pointerFrames<<" period_ns "<<frame.predictedDisplayPeriod<<std::endl;
                    pointerFrames=0;sampleStart=0;
                }
            }
            if(smoke && end.layerCount){
                if(++submitted==5) {
                    std::cout<<"Quad OK"<<std::endl;
                    curved=cylinder;
                    page=(page+1)%pages.size();
                }
                if(submitted>=10 && requested==page && !pending.valid()){
                    std::cout<<(curved?"Cylinder":"Quad")<<" second page OK"<<std::endl;
                    return;
                }
            }
        }
    }
};

int wmain(int argc,wchar_t** argv){
    SetEnvironmentVariableW(L"CHEEKY_OPENXR_LAYER_DISABLE",L"1");
    SetConsoleOutputCP(CP_UTF8);
    try{
        SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
        checkHR(CoInitializeEx(nullptr,COINIT_APARTMENTTHREADED));
        if(argc==3 && std::wstring(argv[1])==L"--test-splats"){
            ComPtr<ID3D11Device> dev;
            ComPtr<ID3D11DeviceContext> ctx;
            checkHR(D3D11CreateDevice(nullptr,D3D_DRIVER_TYPE_HARDWARE,nullptr,0,nullptr,0,D3D11_SDK_VERSION,&dev,nullptr,&ctx));
            SplatPass sp;
            std::ifstream file(argv[2],std::ios::binary);
            std::vector<BYTE> raw(SplatPass::count*32);
            file.seekg(840*840);
            if(!file.read((char*)raw.data(),raw.size()))return 1;
            sp.load(dev.Get(),raw.data());
            D3D11_TEXTURE2D_DESC t{};
            t.Width=t.Height=sp.side;t.Format=DXGI_FORMAT_R8G8B8A8_UNORM_SRGB;
            t.SampleDesc.Count=t.MipLevels=t.ArraySize=1;t.BindFlags=D3D11_BIND_RENDER_TARGET;
            ComPtr<ID3D11Texture2D> out,read;
            checkHR(dev->CreateTexture2D(&t,nullptr,&out));
            ComPtr<ID3D11RenderTargetView> target;
            checkHR(dev->CreateRenderTargetView(out.Get(),nullptr,&target));
            t.BindFlags=0;t.Usage=D3D11_USAGE_STAGING;t.CPUAccessFlags=D3D11_CPU_ACCESS_READ;
            checkHR(dev->CreateTexture2D(&t,nullptr,&read));
            std::vector<UINT> prev(sp.side*sp.side);
            for(float x:{-.032f,.032f,.12f}){
                float data[12]={0,0,1,1,x,0,0,.65f,1,1,1,0};
                D3D11_QUERY_DESC qd{D3D11_QUERY_TIMESTAMP_DISJOINT,0};
                ComPtr<ID3D11Query> dis,startTime,endTime;
                checkHR(dev->CreateQuery(&qd,&dis));qd.Query=D3D11_QUERY_TIMESTAMP;
                checkHR(dev->CreateQuery(&qd,&startTime));checkHR(dev->CreateQuery(&qd,&endTime));
                auto start=GetTickCount64();
                for(int i=0;i<40;i++){
                    if(i==36){ctx->Begin(dis.Get());ctx->End(startTime.Get());}
                    sp.draw(ctx.Get(),target.Get(),data);
                    if(i==36){ctx->End(endTime.Get());ctx->End(dis.Get());}
                }
                ctx->CopyResource(read.Get(),out.Get());
                D3D11_MAPPED_SUBRESOURCE m{};
                checkHR(ctx->Map(read.Get(),0,D3D11_MAP_READ,0,&m));
                UINT64 a=0,b=0;D3D11_QUERY_DATA_TIMESTAMP_DISJOINT freq{};
                if(ctx->GetData(dis.Get(),&freq,sizeof(freq),0)==S_OK && !freq.Disjoint &&
                   ctx->GetData(startTime.Get(),&a,sizeof(a),0)==S_OK && ctx->GetData(endTime.Get(),&b,sizeof(b),0)==S_OK)
                   std::cout<<"GPU ms "<<1000.*(b-a)/freq.Frequency<<" ";
                std::cout<<"ms/view "<<(GetTickCount64()-start)/40.f;
                int changed=0,filled=0;
                for(UINT y=0;y<sp.side;y++)for(UINT j=0;j<sp.side;j++){
                    UINT pixel=((UINT*)((BYTE*)m.pData+y*m.RowPitch))[j];
                    auto& p=prev[y*sp.side+j];changed+=p!=pixel;filled+=(pixel>>24)>32;p=pixel;
                }
                ctx->Unmap(read.Get(),0);
                std::cout<<" filled "<<filled<<" changed "<<changed<<std::endl;
                if(changed<500 || filled<sp.side*sp.side/2)return 1;
            }
            return 0;
        }
        if(argc==2 && std::wstring(argv[1])==L"--test-filter") return testFilter();
        if(argc==2 && std::wstring(argv[1])==L"--test-center"){
            ClientPipe pad;
            if(pad.doubleClick(1000) || !pad.doubleClick(1480) || pad.doubleClick(1700) ||
               pad.doubleClick(2181) || !pad.doubleClick(2300)) return 1;
            if(pad.singleDue(3000) || pad.doubleClick(3100) || pad.singleDue(3580) ||
               !pad.singleDue(3581) || pad.singleDue(3582)) return 1;
            std::cout<<"Single and double click OK"<<std::endl;
            return 0;
        }
        if(argc==1){
            wchar_t path[32768]{};
            GetModuleFileNameW(nullptr,path,32768);
            auto dir=fs::path(path).parent_path();
            auto app=dir/L"jhentai.exe";
            if(fs::exists(app)){
                auto result=ShellExecuteW(nullptr,L"open",app.c_str(),L"--pcvr",dir.c_str(),SW_SHOWNORMAL);
                if(INT_PTR(result)<=32) throw std::runtime_error("Could not launch JHenTai");
                return 0;
            }
        }
        Reader reader;
        if(argc==2 && std::wstring(argv[1])==L"--test-input"){
            if(!reader.interactionTest()) return 1;
            std::cout<<"Hand capture, grip movement, resize, distance, quad and cylinder hit tests OK"<<std::endl;
            return 0;
        }
        if(argc==2 && std::wstring(argv[1])==L"--probe"){reader.init();return 0;}
        reader.diagnostic=argc==2 && std::wstring(argv[1])==L"--test-client";
        if(reader.diagnostic || (argc>=2 && std::wstring(argv[1])==L"--client")){
            if(argc==3) reader.parent=DWORD(_wtoi(argv[2]));
            reader.init();
            reader.run({},0,false);
            return 0;
        }
        bool test=argc>=3 && std::wstring(argv[1])==L"--test";
        int page=0;
        bool smoke=argc>=3 && std::wstring(argv[1])==L"--smoke";
        auto pages=collect(argc-test-smoke,argv+test+smoke,page);
        if(pages.empty()||page<0||page>=int(pages.size())) throw std::runtime_error("没有可读页面，请选择图片文件夹。");
        if(test){
            std::cout<<"start="<<page<<" pages="<<pages.size()<<std::endl;
            for(auto& p:pages){
                auto b=std::async(std::launch::async,decode,p,8192,8192).get();
                std::cout<<p.filename().u8string()<<" "<<b.w<<"x"<<b.h<<std::endl;
            }
            return 0;
        }
        reader.init();
        reader.run(pages,page,smoke);
        return 0;
    }catch(const std::exception& e){
        std::cerr<<e.what()<<std::endl;
        if(argc==1 || (argc>1 && argv[1][0]!=L'-')){std::cout<<"Press Enter to exit.";std::cin.get();}
        return 1;
    }
}
