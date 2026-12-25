// Private working directory per session. One request at a time.
#include "realcugan.h"
#include <cstdio>
#include <io.h>
#include <fcntl.h>
#include <cstdint>
#include <algorithm>

int wmain(int argc, wchar_t** argv) {
    if (argc != 2) return 1;
    _setmode(_fileno(stdin), _O_BINARY);
    _setmode(_fileno(stdout), _O_BINARY);
    ncnn::create_gpu_instance();
    const int gpu = ncnn::get_default_gpu_index();
    if (gpu < 0) return 2;
    {
        RealCUGAN model(gpu, false, 1);
        const std::wstring prefix(argv[1]);
        if (model.load(prefix + L".param", prefix + L".bin")) return 3;
        model.noise = 0;
        model.scale = 2;
        model.tilesize = 256;
        model.prepadding = 18;
        model.syncgap = 3;
        uint32_t dims[2];
        while (fread(dims, sizeof(dims), 1, stdin) == 1) {
            if (!dims[0] || !dims[1] || dims[0]>4096 || dims[1]>4096 ||
                dims[0]*dims[1]>4194304) return 4;
            const int w=dims[0], h=dims[1];
            ncnn::Mat in(w,h,size_t(4),4), out(w*2,h*2,size_t(4),4);
            FILE* src = fopen("page.rgba","rb");
            if (!src || in.empty() || out.empty() || fread(in.data,4,w*h,src)!=w*h) return 5;
            fclose(src);
            auto* bytes = static_cast<unsigned char*>(in.data);
            for(int i=0; i<w*h*4; i+=4) std::swap(bytes[i],bytes[i+2]);
            if (model.process(in,out)) return 6;
            // Flutter bgra8888 expects premultiplied alpha.
            auto* pixels = static_cast<unsigned char*>(out.data);
            for (int i=0;i<w*h*16;i+=4) {
                const unsigned alpha=pixels[i+3];
                if (alpha==255) continue;
                for(int c=0;c<3;++c) pixels[i+c]=(pixels[i+c]*alpha+127)/255;
            }
            FILE* dst = fopen("page.bgra","wb");
            if (!dst || fwrite(out.data,16,w*h,dst)!=w*h || fclose(dst)) return 7;
            if (putchar(1)==EOF || fflush(stdout)) return 8;
        }
    }
    ncnn::destroy_gpu_instance();
    return 0;
}
