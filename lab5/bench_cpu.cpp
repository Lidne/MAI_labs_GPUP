#include <algorithm>
#include <chrono>
#include <cstdio>
#include <vector>

int main() {
    int n;
    if (fread(&n,4,1,stdin)!=1 || n<0 || n>135000000) return 1;
    std::vector<int> data(n), counts(1<<24);
    if (fread(data.data(),4,n,stdin)!=size_t(n)) return 1;
    for (int x : data) if (x<0 || x>=int(counts.size())) return 1;
    auto start = std::chrono::steady_clock::now();
    std::fill(counts.begin(),counts.end(),0);
    for (int x : data) ++counts[x];
    auto out = data.begin();
    for (int i=0; i<int(counts.size()); ++i)
        if (counts[i]) out = std::fill_n(out,counts[i],i);
    std::fprintf(stderr,"%.6f\n",std::chrono::duration<double,std::milli>(
        std::chrono::steady_clock::now()-start).count());
    return fwrite(data.data(),4,n,stdout)!=size_t(n);
}
