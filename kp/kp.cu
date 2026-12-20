#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <limits>
#include <stdexcept>
#include <string>
#include <vector>

#ifdef __CUDACC__
#include <cuda_runtime.h>
#define HD __host__ __device__
#else
#define HD
#endif

#ifndef BLOCK_SIZE
#define BLOCK_SIZE 128
#endif

constexpr float pi = 3.14159265358979323846f;
constexpr float eps = 1e-4f;

struct Vec {
    float x, y, z;
    HD Vec operator+(Vec b) const { return {x+b.x, y+b.y, z+b.z}; }
    HD Vec operator-(Vec b) const { return {x-b.x, y-b.y, z-b.z}; }
    HD Vec operator*(float s) const { return {x*s, y*s, z*s}; }
};

HD float dot(Vec a, Vec b) { return a.x*b.x + a.y*b.y + a.z*b.z; }
HD Vec cross(Vec a, Vec b) {
    return {a.y*b.z-a.z*b.y, a.z*b.x-a.x*b.z, a.x*b.y-a.y*b.x};
}
HD Vec unit(Vec a) { return a * (1.0f / sqrtf(dot(a, a))); }
HD Vec multiply(Vec a, Vec b) { return {a.x*b.x, a.y*b.y, a.z*b.z}; }

struct Triangle { int a, b, c; };
struct Body {
    Vec center, color;
    float radius;
    int count;
    Vec vertices[20];
    Triangle faces[36];
};
struct Scene {
    Body bodies[3];
    Vec floor[4], floorColor, light, lightColor;
};
struct Camera { Vec eye, forward, right, up; float scale; };
struct Ray { Vec origin, direction; };
struct Hit { float t; Vec normal, color; };
struct RGBA { uint8_t r, g, b, a; };
struct Pixel { RGBA rgba; uint32_t rays; };
static_assert(sizeof(RGBA) == 4, "RGBA must contain four bytes");

HD bool intersectTriangle(Vec a, Vec b, Vec c, Vec color, const Ray& ray, Hit& hit) {
    Vec e1 = b-a, e2 = c-a;
    Vec p = cross(ray.direction, e2);
    float det = dot(e1, p);
    if (fabsf(det) < 1e-7f) return false;
    Vec s = ray.origin-a;
    float u = dot(s, p)/det;
    if (u < 0 || u > 1) return false;
    Vec q = cross(s, e1);
    float v = dot(ray.direction, q)/det;
    if (v < 0 || u+v > 1) return false;
    float t = dot(e2, q)/det;
    if (t <= eps || t >= hit.t) return false;
    Vec normal = unit(cross(e1, e2));
    if (det < 0) normal = normal * -1.0f;
    hit = {t, normal, color};
    return true;
}

HD bool intersectBody(const Body& body, const Ray& ray, Hit& hit) {
    // Skip triangles if the ray misses the bounding sphere.
    Vec p = ray.origin - body.center;
    float b = dot(p, ray.direction);
    float c = dot(p, p) - body.radius * body.radius;
    if ((c > 0 && b > 0) || b*b < c - eps) return false;

    bool found = false;
    for (int i = 0; i < body.count; ++i) {
        Triangle f = body.faces[i];
        if (intersectTriangle(body.vertices[f.a], body.vertices[f.b], body.vertices[f.c],
                              body.color, ray, hit))
            found = true;
    }
    return found;
}

HD bool intersectFloor(const Scene& s, const Ray& ray, Hit& hit) {
    return intersectTriangle(s.floor[0], s.floor[1], s.floor[2], s.floorColor, ray, hit)
        || intersectTriangle(s.floor[0], s.floor[2], s.floor[3], s.floorColor, ray, hit);
}

HD bool inShadow(const Scene& s, const Ray& ray, float distance) {
    Hit hit{distance, {}, {}};
    for (int i = 0; i < 3; ++i)
        if (intersectBody(s.bodies[i], ray, hit)) return true;
    return intersectFloor(s, ray, hit);
}

HD Vec trace(const Scene& s, const Ray& ray, uint32_t& rays) {
    Hit hit{1e30f, {}, {}};
    bool found = intersectFloor(s, ray, hit);
    for (int i = 0; i < 3; ++i)
        if (intersectBody(s.bodies[i], ray, hit)) found = true;

    if (!found) {
        float k = fminf(1.0f, fmaxf(0.0f, (ray.direction.z+0.44f)*1.45f));
        return Vec{0.007f, 0.012f, 0.024f} * (1-k) + Vec{0.021f, 0.037f, 0.060f} * k;
    }

    Vec point = ray.origin + ray.direction * hit.t;
    Vec normal = hit.normal;
    if (dot(normal, ray.direction) > 0) normal = normal * -1.0f;
    Vec origin = point + normal * (4*eps);
    Vec toLight = s.light - origin;
    float d2 = dot(toLight, toLight);
    Vec result = hit.color * 0.14f;
    if (d2 <= eps*eps) return result;
    float distance = sqrtf(d2);
    Vec lightDir = toLight * (1.0f / distance);
    float cosine = dot(normal, lightDir);
    if (cosine > 0) {
        ++rays;
        if (!inShadow(s, {origin, lightDir}, distance))
            result = result + multiply(hit.color, s.lightColor) * (cosine * 1.22f / (1 + 0.008f*d2));
    }
    return result;
}

HD uint8_t channel(float c) {
    return static_cast<uint8_t>(255 * sqrtf(fminf(1.0f, fmaxf(0.0f, c))) + 0.5f);
}

HD Pixel renderPixel(const Scene& scene, const Camera& cam, int x, int y,
                     int width, int height, int samples) {
    Vec color{};
    uint32_t rays = 0;
    for (int j = 0; j < samples; ++j) {
        for (int i = 0; i < samples; ++i) {
            float u = (2*(x+(i+0.5f)/samples)-width) * cam.scale;
            float v = (height-2*(y+(j+0.5f)/samples)) * cam.scale;
            Vec direction = unit(cam.forward + cam.right*u + cam.up*v);
            ++rays;
            color = color + trace(scene, {cam.eye, direction}, rays);
        }
    }
    color = color * (1.0f / (samples*samples));
    return {{channel(color.x), channel(color.y), channel(color.z), 255}, rays};
}

#ifdef __CUDACC__
__global__ void renderKernel(Scene scene, Camera camera, int w, int h, int ssaa,
                             Pixel* pixels, size_t count) {
    for (size_t i = blockIdx.x*blockDim.x + threadIdx.x; i < count;
         i += gridDim.x*blockDim.x)
        pixels[i] = renderPixel(scene, camera, i%w, i/w, w, h, ssaa);
}

void cudaCheck(cudaError_t status) {
    if (status != cudaSuccess) throw std::runtime_error(cudaGetErrorString(status));
}
#endif

void setMesh(Body& body, const Vec* vertices, int vertexCount,
             const Triangle* faces, int faceCount) {
    for (int i = 0; i < vertexCount; ++i)
        body.vertices[i] = body.center + vertices[i] * body.radius;
    body.count = faceCount;
    for (int i = 0; i < faceCount; ++i)
        body.faces[i] = faces[i];
}

void buildBodies(Scene& scene) {
    // Unit-radius models with one face down. Each pentagon uses three triangles.
    const Vec octaVertices[] = {
        {0.77667569f, -0.25187604f, -0.57735027f},
        {-0.77667569f, 0.25187604f, 0.57735027f},
        {-0.60646889f, -0.54668286f, -0.57735027f},
        {0.60646889f, 0.54668286f, 0.57735027f},
        {-0.17020680f, 0.79855890f, -0.57735027f},
        {0.17020680f, -0.79855890f, 0.57735027f},
    };
    const Triangle octaFaces[] = {
        {0, 2, 4}, {0, 2, 5}, {0, 3, 4}, {0, 3, 5},
        {1, 2, 4}, {1, 2, 5}, {1, 3, 4}, {1, 3, 5},
    };
    const Vec dodecaVertices[] = {
        {0.22846062f, -0.56243223f, -0.79465447f},
        {-0.51541789f, 0.32073145f, -0.79465447f},
        {0.97972452f, 0.07034862f, -0.18759247f},
        {0.23584601f, 0.95351231f, -0.18759247f},
        {-0.23584601f, -0.95351231f, 0.18759247f},
        {-0.97972452f, -0.07034862f, 0.18759247f},
        {0.51541789f, -0.32073145f, 0.79465447f},
        {-0.22846062f, 0.56243223f, 0.79465447f},
        {0.36965704f, -0.91003447f, -0.18759247f},
        {0.60550305f, 0.04347784f, -0.79465447f},
        {-0.46430663f, -0.39108008f, -0.79465447f},
        {-0.83396367f, 0.51895439f, -0.18759247f},
        {-0.14576085f, -0.58930302f, 0.79465447f},
        {0.75126390f, 0.63278086f, 0.18759247f},
        {0.83396367f, -0.51895439f, 0.18759247f},
        {0.14576085f, 0.58930302f, -0.79465447f},
        {-0.75126390f, -0.63278086f, -0.18759247f},
        {-0.36965704f, 0.91003447f, 0.18759247f},
        {-0.60550305f, -0.04347784f, 0.79465447f},
        {0.46430663f, 0.39108008f, 0.79465447f},
    };
    const Triangle dodecaFaces[] = {
        {0, 10, 1}, {0, 1, 15}, {0, 15, 9}, {0, 8, 14},
        {0, 14, 2}, {0, 2, 9}, {0, 8, 4}, {0, 4, 16},
        {0, 16, 10}, {1, 11, 17}, {1, 17, 3}, {1, 3, 15},
        {1, 10, 16}, {1, 16, 5}, {1, 5, 11}, {2, 9, 15},
        {2, 15, 3}, {2, 3, 13}, {2, 13, 19}, {2, 19, 6},
        {2, 6, 14}, {3, 17, 7}, {3, 7, 19}, {3, 19, 13},
        {4, 16, 5}, {4, 5, 18}, {4, 18, 12}, {4, 8, 14},
        {4, 14, 6}, {4, 6, 12}, {5, 18, 7}, {5, 7, 17},
        {5, 17, 11}, {6, 19, 7}, {6, 7, 18}, {6, 18, 12},
    };
    const Vec icosaVertices[] = {
        {0.30738332f, -0.52348807f, -0.79465447f},
        {0.29966231f, 0.52794580f, -0.79465447f},
        {-0.60704563f, -0.00445773f, -0.79465447f},
        {-0.98222046f, -0.00721276f, 0.18759247f},
        {0.49735667f, -0.84702149f, 0.18759247f},
        {0.48486380f, 0.85423425f, 0.18759247f},
        {0.98222046f, 0.00721276f, -0.18759247f},
        {-0.49735667f, 0.84702149f, -0.18759247f},
        {-0.48486380f, -0.85423425f, -0.18759247f},
        {-0.30738332f, 0.52348807f, 0.79465447f},
        {-0.29966231f, -0.52794580f, 0.79465447f},
        {0.60704563f, 0.00445773f, 0.79465447f},
    };
    const Triangle icosaFaces[] = {
        {0, 1, 2}, {0, 1, 6}, {0, 8, 2}, {0, 4, 6},
        {0, 8, 4}, {1, 2, 7}, {1, 5, 6}, {1, 5, 7},
        {2, 3, 7}, {2, 8, 3}, {3, 9, 7}, {3, 8, 10},
        {3, 9, 10}, {4, 11, 6}, {4, 8, 10}, {4, 10, 11},
        {5, 11, 6}, {5, 9, 7}, {5, 9, 11}, {9, 10, 11},
    };
    setMesh(scene.bodies[0], octaVertices, 6, octaFaces, 8);
    setMesh(scene.bodies[1], dodecaVertices, 20, dodecaFaces, 36);
    setMesh(scene.bodies[2], icosaVertices, 12, icosaFaces, 20);
}

struct Motion {
    float r, z, phi, ar, az, wr, wz, wphi, pr, pz;
    Vec at(float t) const {
        float radius = r + ar*sinf(wr*t+pr), angle = phi+wphi*t;
        return {radius*cosf(angle), radius*sinf(angle), z+az*sinf(wz*t+pz)};
    }
};

Camera makeCamera(const Motion& c, const Motion& n, float t, int width, float fov) {
    Vec eye = c.at(t), toward = n.at(t)-eye;
    if (dot(toward, toward) < eps*eps) throw std::runtime_error("camera and target coincide");
    Vec forward = unit(toward);
    Vec right = cross(forward, Vec{0,0,1});
    if (dot(right, right) < eps*eps) right = cross(forward, Vec{0,1,0});
    right = unit(right);
    return {eye, forward, right, cross(right, forward), tanf(fov*pi/360)/width};
}

const char* defaultConfig = R"(144
frames/frame_%d.data
640 360 55
10.1 4.5 -1.57  0.45 1.05  2 2 1  0.3 0.1
0.19 0.76 0   0.07 0.16  2 1 1  0 0.4
-2.12 0.48 0.692820  0.027 0.53 0.64  1.20 0 0 0
0 -1.06 1.064837  0.99 0.31 0.075  1.34 0 0 0
2.04 0.54 0.929745  0.47 0.18 0.89  1.17 0 0 0
-5.4 -5.4 0   5.4 -5.4 0   5.4 5.4 0   -5.4 5.4 0   -  0.17 0.24 0.34  0
1
-3.7 -4.1 7.7  1 0.96 0.89
0 2
)";

Vec readVec() {
    Vec a{};
    if (!(std::cin >> a.x >> a.y >> a.z)) throw std::runtime_error("invalid vector");
    return a;
}

Motion readMotion() {
    Motion m{};
    if (!(std::cin >> m.r >> m.z >> m.phi >> m.ar >> m.az >> m.wr >> m.wz
                   >> m.wphi >> m.pr >> m.pz)) throw std::runtime_error("invalid camera motion");
    return m;
}

void writeFrame(const std::string& path, int w, int h, const std::vector<RGBA>& image) {
    std::ofstream out(path, std::ios::binary);
    const uint32_t dims[] = {static_cast<uint32_t>(w), static_cast<uint32_t>(h)};
    for (uint32_t value : dims) {
        uint8_t bytes[] = {uint8_t(value), uint8_t(value>>8), uint8_t(value>>16), uint8_t(value>>24)};
        out.write(reinterpret_cast<const char*>(bytes), sizeof(bytes));
    }
    out.write(reinterpret_cast<const char*>(image.data()), image.size()*sizeof(RGBA));
    out.close();
    if (!out) throw std::runtime_error("cannot write " + path);
}

void run(bool gpu) {
    int frames, w, h;
    float fov;
    std::string path;
    if (!(std::cin >> frames >> path >> w >> h >> fov) ||
        frames < 1 || w < 1 || h < 1 || !(fov > 0 && fov < 180))
        throw std::runtime_error("invalid frame parameters");
    auto marker = path.find("%d");
    if (marker == std::string::npos || path.find("%d", marker+2) != std::string::npos)
        throw std::runtime_error("output path must contain one %d");
    Motion eye = readMotion(), target = readMotion();

    Scene scene{};
    for (int i = 0; i < 3; ++i) {
        auto& body = scene.bodies[i];
        body.center = readVec();
        body.color = readVec();
        float reflection, transparency;
        int edgeLights;
        if (!(std::cin >> body.radius >> reflection >> transparency >> edgeLights) || body.radius <= 0)
            throw std::runtime_error("invalid solid parameters");
    }
    buildBodies(scene);
    for (Vec& p : scene.floor) p = readVec();
    std::string texture;
    float reflection;
    int lights;
    if (!(std::cin >> texture)) throw std::runtime_error("missing floor texture field");
    scene.floorColor = readVec();
    if (!(std::cin >> reflection >> lights) || lights < 1 || lights > 4)
        throw std::runtime_error("invalid light count");
    for (int i = 0; i < lights; ++i) {
        Vec position = readVec(), color = readVec();
        if (i == 0) { scene.light = position; scene.lightColor = color; }
    }
    int depth, ssaa;
    if (!(std::cin >> depth >> ssaa) || ssaa < 1 ||
        2ULL * ssaa * ssaa > std::numeric_limits<uint32_t>::max())
        throw std::runtime_error("invalid SSAA");
    size_t count = static_cast<size_t>(w)*h;
    std::vector<RGBA> image(count);
    std::vector<Pixel> pixels(gpu ? count : 0);
#ifdef __CUDACC__
    struct DeviceBuffer {
        Pixel* ptr = nullptr;
        ~DeviceBuffer() { if (ptr) cudaFree(ptr); }
    } device;
    if (gpu) cudaCheck(cudaMalloc(reinterpret_cast<void**>(&device.ptr), count*sizeof(Pixel)));
#else
    if (gpu) throw std::runtime_error("GPU mode requires a build with nvcc");
#endif

    for (int f = 0; f < frames; ++f) {
        float t = 2*pi*(float(f)/frames);
        Camera camera = makeCamera(eye, target, t, w, fov);
        uint64_t rays = 0;
        auto start = std::chrono::steady_clock::now();
        if (gpu) {
#ifdef __CUDACC__
            renderKernel<<<256, BLOCK_SIZE>>>(scene, camera, w, h, ssaa, device.ptr, count);
            cudaCheck(cudaGetLastError());
            cudaCheck(cudaMemcpy(pixels.data(), device.ptr, count*sizeof(Pixel), cudaMemcpyDeviceToHost));
            for (size_t i = 0; i < count; ++i) {
                image[i] = pixels[i].rgba;
                rays += pixels[i].rays;
            }
#endif
        } else {
            for (int y = 0; y < h; ++y) for (int x = 0; x < w; ++x) {
                Pixel pixel = renderPixel(scene, camera, x, y, w, h, ssaa);
                image[static_cast<size_t>(y)*w+x] = pixel.rgba;
                rays += pixel.rays;
            }
        }
        double ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now()-start).count();
        std::string framePath = path;
        framePath.replace(marker, 2, std::to_string(f));
        writeFrame(framePath, w, h, image);
        std::cout << f << '\t' << std::fixed << std::setprecision(3) << ms << '\t' << rays << '\n';
    }
}

int main(int argc, char** argv) {
    try {
        std::string mode = argc == 2 ? argv[1] : "--gpu";
        if (argc > 2 || (mode != "--cpu" && mode != "--gpu" && mode != "--default"))
            throw std::runtime_error("use --cpu, --gpu or --default");
        if (mode == "--default") std::cout << defaultConfig;
        else run(mode == "--gpu");
    } catch (const std::exception& e) {
        std::cerr << "ERROR: " << e.what() << '\n';
    }
    return 0;
}
