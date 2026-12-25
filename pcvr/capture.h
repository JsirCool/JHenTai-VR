#pragma once
#include <winrt/base.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Graphics.Capture.h>
#include <winrt/Windows.Graphics.DirectX.Direct3D11.h>
#include <windows.graphics.capture.interop.h>
#include <windows.graphics.directx.direct3d11.interop.h>
#include <dwmapi.h>
#include <d3d11_4.h>

namespace cap=winrt::Windows::Graphics::Capture;
namespace wdx=winrt::Windows::Graphics::DirectX;
struct Capture {
    HWND hwnd=nullptr;
    DWORD pid=0;
    wdx::Direct3D11::IDirect3DDevice device{nullptr};
    cap::Direct3D11CaptureFramePool pool{nullptr};
    cap::GraphicsCaptureSession session{nullptr};
    cap::GraphicsCaptureItem item{nullptr};
    winrt::Windows::Graphics::SizeInt32 extent{};
    static constexpr auto format=wdx::DirectXPixelFormat::B8G8R8A8UIntNormalized;
    ComPtr<ID3D11Texture2D> source;
    int w=0,h=0;
    float crop[4]={0,0,1,1};
    ~Capture(){stop();}
    void stop() noexcept {
        try{ if(session) session.Close(); if(pool) pool.Close(); } catch(...){}
        pool=nullptr;session=nullptr;
    }
    bool start(ID3D11Device* gpu,DWORD parent){
        if(!parent) return false;
        pid=parent;
        EnumWindows([](HWND window,LPARAM param)->BOOL {
            auto self=reinterpret_cast<Capture*>(param);
            DWORD owner=0;
            GetWindowThreadProcessId(window,&owner);
            if(owner!=self->pid || !IsWindowVisible(window) || GetWindow(window,GW_OWNER)) return TRUE;
            wchar_t type[128]{};
            GetClassNameW(window,type,128);
            if(wcscmp(type,L"FLUTTER_RUNNER_WIN32_WINDOW")!=0) return TRUE;
            self->hwnd=window;
            return FALSE;
        },reinterpret_cast<LPARAM>(this));
        if(!hwnd) return false;
        try {
            if(!cap::GraphicsCaptureSession::IsSupported()) return false;
            ComPtr<ID3D11Multithread> mt;
            checkHR(gpu->QueryInterface(IID_PPV_ARGS(&mt)));
            mt->SetMultithreadProtected(TRUE);
            ComPtr<IDXGIDevice> dxgi;
            checkHR(gpu->QueryInterface(IID_PPV_ARGS(&dxgi)));
            winrt::com_ptr<IInspectable> inspect;
            checkHR(CreateDirect3D11DeviceFromDXGIDevice(dxgi.Get(),inspect.put()));
            device=inspect.as<wdx::Direct3D11::IDirect3DDevice>();
            auto factory=winrt::get_activation_factory<cap::GraphicsCaptureItem,IGraphicsCaptureItemInterop>();
            checkHR(factory->CreateForWindow(hwnd,winrt::guid_of<cap::GraphicsCaptureItem>(),winrt::put_abi(item)));
            extent=item.Size();
            pool=cap::Direct3D11CaptureFramePool::CreateFreeThreaded(device,format,2,extent);
            session=pool.CreateCaptureSession(item);
            session.IsCursorCaptureEnabled(false);
            try {session.MinUpdateInterval(std::chrono::milliseconds(6));} catch(...){}
            session.StartCapture();
            return true;
        } catch(...){stop();return false;}
    }
    bool poll(ID3D11Device* gpu,ID3D11DeviceContext* ctx,float aspect){
        auto frame=pool.TryGetNextFrame();
        if(!frame) return false;
        // Drain at most the other slot after a stall or a grip drag.
        if(auto latest=pool.TryGetNextFrame()){frame.Close();frame=latest;}
        auto sz=frame.ContentSize();
        if(sz.Width<=0 || sz.Height<=0) return false;
        if(sz.Width!=extent.Width || sz.Height!=extent.Height){
            frame.Close();extent=sz;
            pool.Recreate(device,format,2,sz);
            return false;
        }
        auto access=frame.Surface().as<Windows::Graphics::DirectX::Direct3D11::IDirect3DDxgiInterfaceAccess>();
        ComPtr<ID3D11Texture2D> tex;
        checkHR(access->GetInterface(IID_PPV_ARGS(&tex)));
        if(w!=sz.Width||h!=sz.Height){
            D3D11_TEXTURE2D_DESC desc{};
            tex->GetDesc(&desc);
            desc.BindFlags=D3D11_BIND_SHADER_RESOURCE;
            desc.MiscFlags=0;desc.Usage=D3D11_USAGE_DEFAULT;desc.CPUAccessFlags=0;
            checkHR(gpu->CreateTexture2D(&desc,nullptr,source.ReleaseAndGetAddressOf()));
            w=sz.Width;h=sz.Height;
        }
        ctx->CopyResource(source.Get(),tex.Get());
        frame.Close();
        RECT client{},bounds{};
        POINT pos{};
        GetClientRect(hwnd,&client);ClientToScreen(hwnd,&pos);
        float cx=w*.5f,cy=h*.5f,cw=float(w),ch=float(h);
        if(SUCCEEDED(DwmGetWindowAttribute(hwnd,DWMWA_EXTENDED_FRAME_BOUNDS,&bounds,sizeof(bounds))) &&
            client.right>0 && client.bottom>0 && abs(bounds.right-bounds.left-w)<4 && abs(bounds.bottom-bounds.top-h)<4){
            cw=float(client.right);ch=float(client.bottom);
            cx=pos.x-bounds.left+cw*.5f;cy=pos.y-bounds.top+ch*.5f;
        }
        cw=std::min(cw,ch*aspect);ch=cw/aspect;
        crop[0]=(cx-cw*.5f)/w;crop[1]=(cy-ch*.5f)/h;crop[2]=cw/w;crop[3]=ch/h;
        return true;
    }
};
