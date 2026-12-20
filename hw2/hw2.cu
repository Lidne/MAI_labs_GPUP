#include <cstdio>
#include <cstdlib>

int main() {
    int n;
    if (std::scanf("%d", &n) != 1 || n < 0) {
        std::fprintf(stderr, "ERROR: invalid array size\n");
        return 0;
    }

    float* values = static_cast<float*>(std::malloc(n * sizeof(float)));
    if (values == nullptr && n > 0) {
        std::fprintf(stderr, "ERROR: memory allocation failed\n");
        return 0;
    }

    for (int i = 0; i < n; ++i) {
        if (std::scanf("%f", &values[i]) != 1) {
            std::fprintf(stderr, "ERROR: expected %d array elements\n", n);
            std::free(values);
            return 0;
        }
    }

    for (int end = n - 1; end > 0; --end) {
        bool swapped = false;
        for (int i = 0; i < end; ++i) {
            if (values[i] > values[i + 1]) {
                const float temp = values[i];
                values[i] = values[i + 1];
                values[i + 1] = temp;
                swapped = true;
            }
        }
        if (!swapped) {
            break;
        }
    }

    for (int i = 0; i < n; ++i) {
        if (i > 0) {
            std::putchar(' ');
        }
        std::printf("%.6e", values[i]);
    }
    std::putchar('\n');
    std::free(values);
}
