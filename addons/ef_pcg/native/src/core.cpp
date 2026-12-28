#include "clusters.hpp"
#include "meadow.hpp"
#include "raster.hpp"
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/godot.hpp>
#include <godot_cpp/templates/sort_array.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>
#include <godot_cpp/variant/transform3d.hpp>
#include <algorithm>
#include <cmath>
#include <vector>

using namespace godot;
namespace {
// SplitMix64 finalizer. Each channel is a pure function of a global cell, never
// of traversal order, scene IDs, filtering, or the previous page's RNG.
uint64_t mix64(uint64_t x) {
    x = (x ^ (x >> 30)) * UINT64_C(0xbf58476d1ce4e5b9);
    x = (x ^ (x >> 27)) * UINT64_C(0x94d049bb133111eb);
    return x ^ (x >> 31);
}
double unit(uint64_t x) { return double(mix64(x) >> 11) * 0x1.0p-53; }
// Avoid counting a phantom last row when a decimal cell size divides
// the extent exactly (e.g. 350 / 0.35). Keep in sync with studio/scatter.gd.
double grid(double q) {
    const double nearest=std::round(q);
    return std::abs(q-nearest)<1e-9 ? nearest : q;
}
double fade(double a, double b, double x) {
    const double t = std::clamp((x-a)/(b-a), 0.0, 1.0);
    return t*t*(3.0-2.0*t);
}

struct Obstacle {
    PackedVector2Array verts;
    Rect2 bounds;
    bool blocks(Vector2 p, double radius2) const {
        if (p.x < bounds.position.x || p.y < bounds.position.y ||
            p.x > bounds.get_end().x || p.y > bounds.get_end().y) return false;
        bool inside = false;
        const Vector2 *v = verts.ptr();
        Vector2 a = v[verts.size()-1];
        for (int64_t i=0; i<verts.size(); ++i) {
            const Vector2 b=v[i], d=b-a;
            const real_t dd=d.length_squared();
            const real_t t=dd>0 ? std::clamp((p-a).dot(d)/dd,real_t(0),real_t(1)) : 0;
            if (p.distance_squared_to(a+d*t)<=radius2) return true;
            if ((a.y>p.y)!=(b.y>p.y) && p.x < a.x + (p.y-a.y)*d.x/d.y) inside=!inside;
            a=b;
        }
        return inside && verts.size()>=3;
    }
};

double width_delta(const PackedVector2Array &samples, double station) {
    if (samples.is_empty()) return 0;
    int64_t lo=0, hi=samples.size()-1;
    while (hi>lo+1) {
        const int64_t m=(hi+lo)/2;
        if (samples[m].x < station) lo=m;
        else hi=m;
    }
    const auto a=samples[lo], b=samples[hi];
    const double w=std::clamp((station-a.x)/std::max(double(b.x)-a.x,0.00001),0.0,1.0);
    return a.y+(double(b.y)-a.y)*w;
}

struct Join {
    Rect2 area;
    double length;
    bool blend;
    Vector2 axis;
    Vector4 style;
    Color tint;
};

class EFPCGCore : public RefCounted {
    GDCLASS(EFPCGCore, RefCounted)
protected:
    static void _bind_methods() {
        ClassDB::bind_method(D_METHOD("scatter","bounds","spacing","seed","density","excluded","clearance"),
                             &EFPCGCore::scatter, DEFVAL(Array()), DEFVAL(0.0));
        ClassDB::bind_method(D_METHOD("instance_buffer","points","origin","spacing","seed","scale"),
                             &EFPCGCore::instance_buffer);
        ClassDB::bind_method(D_METHOD("select_regions","cells","active","at","span","radius","margin","overview","limit"),
                             &EFPCGCore::select_regions);
        ClassDB::bind_method(D_METHOD("surface_channels","points","distances","local_uv","frame","settings"),
                             &EFPCGCore::surface_channels);
        ClassDB::bind_method(D_METHOD("smooth_path","handles","closed","weights","strength"),
                             &EFPCGCore::smooth_path);
    }
public:
    PackedVector3Array scatter(Rect2 bounds, double spacing, int64_t seed, double density,
                               const Array &excluded, double clearance) const {
        PackedVector3Array result;
        if (!(spacing>0 && density>0 && clearance>=0) || !std::isfinite(spacing) || !std::isfinite(clearance) ||
            !bounds.position.is_finite() || !bounds.get_end().is_finite() || !bounds.has_area()) return result;
        const Vector2 end=bounds.get_end();
        const double x0=std::floor(grid(bounds.position.x/spacing)), z0=std::floor(grid(bounds.position.y/spacing));
        const double x1=std::ceil(grid(end.x/spacing)), z1=std::ceil(grid(end.y/spacing));
        if (x0 < INT32_MIN || z0 < INT32_MIN || x1 > INT32_MAX || z1 > INT32_MAX ||
            (x1-x0)*(z1-z0)>1000000 || x1<=x0 || z1<=z0) return result;
        std::vector<Obstacle> obstacles;
        for (int64_t i=0;i<excluded.size();++i) {
            if (excluded[i].get_type()!=Variant::PACKED_VECTOR2_ARRAY) return {};
            PackedVector2Array poly=excluded[i];
            if (poly.is_empty()) continue;
            Rect2 r(poly[0], Vector2());
            for (int64_t j=0;j<poly.size();++j) {
                if (!poly[j].is_finite()) return {};
                r.expand_to(poly[j]);
            }
            r=r.grow(real_t(clearance));
            if (r.intersects(bounds,true)) obstacles.push_back({poly,r});
        }
        result.resize(int64_t((x1-x0)*(z1-z0)));
        Vector3 *out=result.ptrw();
        int64_t n=0;
        for (int64_t z=int64_t(z0);z<int64_t(z1);++z) {
            for (int64_t x=int64_t(x0);x<int64_t(x1);++x) {
                const uint64_t id=(uint64_t(uint32_t(z))<<32)|uint32_t(x);
                const uint64_t key=mix64(id ^ mix64(uint64_t(seed)+UINT64_C(0x9e3779b97f4a7c15)));
                if (unit(key)>=density) continue;
                const Vector2 p(real_t((x+0.08+0.84*unit(key+1))*spacing),
                                real_t((z+0.08+0.84*unit(key+2))*spacing));
                if (!bounds.has_point(p)) continue;
                bool blocked=false;
                for (const auto &obstacle:obstacles) {
                    if (obstacle.blocks(p,clearance*clearance)) { blocked=true; break; }
                }
                if (!blocked) out[n++]=Vector3(p.x,0,p.y);
            }
        }
        result.resize(n);
        return result;
    }

    // MultiMesh TRANSFORM_3D uses three rows of four floats. Derive yaw and
    // scale from the stable cell ID, so an exclusion never shifts later poses.
    PackedFloat32Array instance_buffer(const PackedVector3Array &points, Vector2 origin,
                                      double spacing, int64_t seed, double scale) const {
        PackedFloat32Array result;
        const int64_t n=points.size();
        if (!n || n>1000000 || !origin.is_finite() || !std::isfinite(scale) ||
            !(spacing>0) || !std::isfinite(spacing)) return result;
        result.resize(n*12);
        float *dst=result.ptrw();
        const auto *src=points.ptr();
        for (int64_t i=0; i<n; ++i,dst+=12) {
            const Vector3 p=src[i];
            const double x=std::floor(p.x/spacing), z=std::floor(p.z/spacing);
            if (!p.is_finite() || x<INT32_MIN || x>INT32_MAX || z<INT32_MIN || z>INT32_MAX) return {};
            const uint32_t bits=Variant(Vector3i(int32_t(x),int32_t(seed),int32_t(z))).hash();
            const double angle=6.2831853071795864769*(bits&65535)/65536.;
            const double s=scale*(.75+.5*(bits>>16)/65535.);
            dst[0]=float(s*std::cos(angle)); dst[1]=0; dst[2]=float(s*std::sin(angle)); dst[3]=p.x-origin.x;
            dst[4]=0; dst[5]=float(s); dst[6]=0; dst[7]=0;
            dst[8]=-dst[2]; dst[9]=0; dst[10]=dst[0]; dst[11]=p.z-origin.y;
        }
        return result;
    }

    Dictionary select_regions(const Dictionary &cells, const Dictionary &active, Vector2 at, double span,
                              double radius, double margin, bool overview, int64_t limit) const {
        Dictionary output;
        if (limit<=0 || span<=0 || !std::isfinite(span) || !at.is_finite()) return output;
        radius=std::max(0.,radius);
        const double keep=radius+std::max(0.,margin);
        const Array keys=cells.keys();
        struct Candidate { Vector2i cell; double distance; };
        struct Less { bool operator()(const Candidate &a,const Candidate &b) const { return a.distance < b.distance; } };
        std::vector<Candidate> wanted;
        wanted.reserve(keys.size());
        Candidate closest{{},INFINITY};
        for (int64_t i=0;i<keys.size();++i) {
            if (keys[i].get_type()!=Variant::VECTOR2I) continue;
            const Vector2i cell=keys[i];
            const Vector2 lo=Vector2(cell)*real_t(span);
            const double d=at.distance_to(at.clamp(lo,lo+Vector2(span,span)));
            if (d < closest.distance) closest={cell,d};
            if (overview || d<=radius || (d<=keep && active.has(cell))) wanted.push_back({cell,d});
        }
        if (wanted.empty() && std::isfinite(closest.distance)) wanted.push_back(closest);
        for (const auto &c:wanted) output[c.cell]=c.distance;
        if (int64_t(wanted.size())>limit) {
            // Same tie handling as Godot Array.sort_custom. Preserve insertion
            // order in the result so streaming requests have the same priority.
            SortArray<Candidate,Less>().sort(wanted.data(),int64_t(wanted.size()));
            for (size_t i=size_t(limit);i<wanted.size();++i) output.erase(wanted[i].cell);
        }
        return output;
    }

    // One pass over contiguous surface buffers. Seam dictionaries are unpacked
    // once per mesh, not once per vertex. All per-call scratch is local.
    Dictionary surface_channels(const PackedVector3Array &points,const PackedFloat32Array &borders,
                                PackedVector2Array uv,Transform3D frame,const Dictionary &settings) const {
        const int64_t n=points.size(), top=settings.get("top",n);
        if (n==0 || n>INT32_MAX/4 || top<0 || top>n || borders.size()!=n || uv.size()!=n) return {};
        const bool route=settings.get("route",false);
        const double width=settings.get("width",0.);
        const PackedVector2Array samples=settings.get("widths",PackedVector2Array());
        const Array seams=settings.get("seams",Array());
        bool any_blend=false;
        std::vector<Join> joins;
        for (int64_t i=0;i<seams.size();++i) {
            if (seams[i].get_type()!=Variant::DICTIONARY) return {};
            const Dictionary d=seams[i];
            Join j{};
            j.area=d.get("rect",Rect2());
            j.length=d.get("distance",0.0);
            if (!(j.length>0)) continue;
            j.blend=d.get("blend",false);
            if (j.blend) {
                any_blend=true;
                const double rad=double(d.get("tile_angle",0.0))*0.01745329251994329577;
                j.axis=Vector2::from_angle(real_t(rad));
                j.style=d.get("style",Vector4());
                j.tint=d.get("tint",Color());
            }
            joins.push_back(j);
        }
        PackedVector2Array uv2;
        PackedFloat32Array road,kinds,colors,axes;
        uv2.resize(n);
        if (route) road.resize(4*n);
        if (any_blend) { kinds.resize(4*n); colors.resize(4*n); axes.resize(2*n); }
        const auto *xyz=points.ptr();
        const float *edges=borders.ptr();
        auto *coords=uv.ptrw(), *extra=uv2.ptrw();
        float *strip=route?road.ptrw():nullptr;
        float *st=any_blend?kinds.ptrw():nullptr, *tint=any_blend?colors.ptrw():nullptr;
        float *dir=any_blend?axes.ptrw():nullptr;
        for (int64_t i=0;i<n;++i) {
            const Vector3 world=frame.xform(xyz[i]);
            const Vector2 at(world.x,world.z);
            extra[i]=Vector2(edges[i], i>=top ? 1 : 0);
            const bool painted=route && i<top && edges[i]>=0;
            const Join *best=nullptr;
            double distance=INFINITY, visibility=1.;
            if (painted || any_blend) for (const Join &j:joins) {
                const double gap=at.distance_to(at.clamp(j.area.position,j.area.get_end()));
                if (painted && gap<j.length) visibility=std::min(visibility,fade(.04*j.length,j.length,gap));
                if (j.blend && gap<=j.length+.48 && gap/j.length<distance) {
                    distance=gap/j.length;
                    best=&j;
                }
            }
            if (painted) {
                strip[4*i]=coords[i].x; strip[4*i+1]=coords[i].y;
                strip[4*i+2]=float((width+width_delta(samples,coords[i].y))*.5);
                strip[4*i+3]=float(visibility);
            }
            coords[i]=at;
            if (best) {
                dir[i*2]=best->axis.x; dir[i*2+1]=best->axis.y;
                for (int j=0;j<4;++j) st[4*i+j]=best->style[j];
                tint[4*i]=best->tint.r; tint[4*i+1]=best->tint.g; tint[4*i+2]=best->tint.b;
                tint[4*i+3]=float(1.-fade(.028,1.,distance));
            }
        }
        Dictionary out;
        out["coordinates"]=uv; out["uv2"]=uv2; out["route"]=road;
        out["kinds"]=kinds; out["colors"]=colors; out["directions"]=axes;
        return out;
    }

    // Curve3D stores triples of incoming handle, outgoing handle and position.
    // Only horizontal components are smoothed. Compute simultaneous updates.
    PackedVector3Array smooth_path(PackedVector3Array handles,bool closed,const Dictionary &weights,double strength) const {
        const int64_t n=handles.size()/3;
        if (handles.size()%3 || n<3 || !(strength>0) || !std::isfinite(strength)) return handles;
        std::vector<std::pair<int64_t,double>> selected;
        const Array ids=weights.keys();
        for (int64_t i=0;i<ids.size();++i) {
            if (ids[i].get_type()!=Variant::INT) continue;
            const int64_t k=ids[i];
            const double w=weights[ids[i]];
            if (k>=0 && k<n && std::isfinite(w)) selected.emplace_back(k,w);
        }
        std::vector<Vector3> next(selected.size());
        Vector3 *v=handles.ptrw();
        auto point=[&](int64_t i)->Vector3& { return v[3*((i+n)%n)+2]; };
        for (int pass=0;pass<2;++pass) {
            size_t j=0;
            for (auto [i,w]:selected) {
                const Vector3 a=point(i-1),p=point(i),b=point(i+1);
                const double da=(p-a).slide(Vector3(0,1,0)).length(),db=(b-p).slide(Vector3(0,1,0)).length();
                Vector3 target=a.lerp(b,real_t(da/std::max(.001,da+db)));
                target.y=p.y;
                next[j++]=(!closed && (i==0 || i==n-1))?p:p.lerp(target,real_t(.46*strength*w));
            }
            j=0;
            for (auto &entry:selected) point(entry.first)=next[j++];
        }
        const Vector3 up(0,1,0);
        for (auto [i,w]:selected) {
            const bool before=closed || i>0, after=closed || i<n-1;
            const Vector3 a=before?(point(i)-point(i-1)).slide(up):Vector3();
            const Vector3 b=after?(point(i+1)-point(i)).slide(up):Vector3();
            const Vector3 dir=(a.normalized()+b.normalized()).normalized();
            if (dir.is_zero_approx()) continue;
            const real_t f=real_t(std::min(1.,strength*2.)*w);
            if (before) {
                auto &h=v[3*i];
                const double length=after?std::min(double(a.length()),b.length()*1.5):a.length();
                h=h.lerp(-dir*real_t(length)*real_t(.3)+up*h.y,f);
            }
            if (after) {
                auto &h=v[3*i+1];
                const double length=before?std::min(double(b.length()),a.length()*1.5):b.length();
                h=h.lerp(dir*real_t(length)*real_t(.3)+up*h.y,f);
            }
        }
        return handles;
    }
};

void initialize(ModuleInitializationLevel level) {
    if (level!=MODULE_INITIALIZATION_LEVEL_SCENE) return;
    GDREGISTER_CLASS(EFPCGCore);
    GDREGISTER_CLASS(EFPCGRaster);
    GDREGISTER_CLASS(EFPCGClusters);
    GDREGISTER_CLASS(EFPCGMeadow);
}
void terminate(ModuleInitializationLevel) {}
}
extern "C" GDExtensionBool GDE_EXPORT ef_pcg_init(GDExtensionInterfaceGetProcAddress proc,
        GDExtensionClassLibraryPtr lib, GDExtensionInitialization *init) {
    GDExtensionBinding::InitObject binding(proc,lib,init);
    binding.register_initializer(initialize);
    binding.register_terminator(terminate);
    binding.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_SCENE);
    return binding.init();
}
