#pragma once
#include <string>
#include <wincodec.h>
#include <shlobj.h>
#include <shlwapi.h>
#include <wrl/client.h>
#include <filesystem>
#include <vector>
#include <algorithm>
#include <iostream>
#include <future>
#include <cmath>
using Microsoft::WRL::ComPtr;
namespace fs = std::filesystem;
using Pages = std::vector<fs::path>;

void checkHR(HRESULT hr) {
    if (FAILED(hr)) throw std::runtime_error("Windows HRESULT " + std::to_string(hr));
}

Pages collect(int argc, wchar_t** argv, int& current) {
    Pages pages;
    if (argc >= 3 && std::wstring(argv[1]) == L"--stdin") {
        current = _wtoi(argv[2]);
        std::string line;
        while (std::getline(std::cin, line)) {
            if (!line.empty()) pages.push_back(fs::u8path(line));
        }
        return pages;
    }
    fs::path input;
    if (argc > 1) input = fs::absolute(argv[1]);
    else {
        ComPtr<IFileOpenDialog> dialog;
        checkHR(CoCreateInstance(CLSID_FileOpenDialog,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&dialog)));
        dialog->SetOptions(FOS_PICKFOLDERS | FOS_FORCEFILESYSTEM | FOS_DONTADDTORECENT);
        dialog->SetTitle(L"选择漫画图片文件夹");
        if (FAILED(dialog->Show(nullptr))) return {};
        ComPtr<IShellItem> item;
        checkHR(dialog->GetResult(&item));
        PWSTR path;
        checkHR(item->GetDisplayName(SIGDN_FILESYSPATH,&path));
        input = path;
        CoTaskMemFree(path);
    }
    for (auto& e : fs::directory_iterator(fs::is_directory(input) ? input : input.parent_path())) {
        if (e.is_regular_file() && PathMatchSpecW(e.path().c_str(),L"*.jpg;*.jpeg;*.png;*.bmp;*.webp;*.gif;*.tif;*.tiff"))
            pages.push_back(e.path());
    }
    std::sort(pages.begin(),pages.end(),[](auto& a,auto& b){return StrCmpLogicalW(a.c_str(),b.c_str())<0;});
    auto it = std::find(pages.begin(),pages.end(),input);
    if (it != pages.end()) current = int(it-pages.begin());
    return pages;
}

struct Bitmap {
    UINT w=0,h=0;
    std::vector<BYTE> pixels;
};
Bitmap decode(fs::path file, UINT maxW, UINT maxH) {
    checkHR(CoInitializeEx(nullptr,COINIT_MULTITHREADED));
    struct Cleanup { ~Cleanup(){ CoUninitialize(); } } cleanup;
    ComPtr<IWICImagingFactory> factory;
    checkHR(CoCreateInstance(CLSID_WICImagingFactory,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&factory)));
    ComPtr<IWICBitmapDecoder> decoder;
    checkHR(factory->CreateDecoderFromFilename(file.c_str(),nullptr,GENERIC_READ,WICDecodeMetadataCacheOnDemand,&decoder));
    ComPtr<IWICBitmapFrameDecode> frame;
    checkHR(decoder->GetFrame(0,&frame));
    UINT w,h;
    checkHR(frame->GetSize(&w,&h));
    if (!w || !h) throw std::runtime_error("Empty image");
    double scale = std::min({1.,double(maxW)/w,double(maxH)/h,sqrt(33554432./w/h)});
    Bitmap b{std::max(1u,UINT(w*scale)),std::max(1u,UINT(h*scale))};
    ComPtr<IWICBitmapSource> source=frame;
    if (scale<1) {
        ComPtr<IWICBitmapScaler> scaler;
        checkHR(factory->CreateBitmapScaler(&scaler));
        checkHR(scaler->Initialize(frame.Get(),b.w,b.h,WICBitmapInterpolationModeFant));
        source=scaler;
    }
    ComPtr<IWICFormatConverter> conv;
    checkHR(factory->CreateFormatConverter(&conv));
    checkHR(conv->Initialize(source.Get(),GUID_WICPixelFormat32bppRGBA,WICBitmapDitherTypeNone,nullptr,0,WICBitmapPaletteTypeCustom));
    b.pixels.resize(b.w*b.h*4);
    checkHR(conv->CopyPixels(nullptr,b.w*4,UINT(b.pixels.size()),b.pixels.data()));
    return b;
}

