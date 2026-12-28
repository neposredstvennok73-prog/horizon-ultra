// Rain-only helpers. Actual engine wetness provides temporal accumulation and drying.
fn wet_climate() -> bool {
    return frame.dimension==0 && frame.precipitation!=2u && frame.temperature>=0.15 && frame.downfall>0.05;
}
// Native wetness retains the long soak/dry tail. A direct rain term gives the first wet patches promptly,
// even in an offscreen capture whose render history advances only on exported frames.
fn rain_soak()->f32 {
    let retained=clamp(frame.wetness,0.0,1.0);
    let fresh=clamp(frame.rain,0.0,1.0)*0.60;
    return 1.0-(1.0-retained)*(1.0-fresh);
}
// Ordinary rain film/absorbed moisture. The engine supplies one global
// retained wetness value (rises ~30s; dries ~10s); bounded exposure/material estimate,
// not per-block stored rainfall history or a simulated water table.
// Geometry's smooth skylight is the only local shelter proxy available to
// this shader. The separate puddle marker uses the strict sky-light gate.
fn surface_wetness(material:u32,world:vec3<f32>,normal:vec3<f32>,skylight:f32)->f32 {
    if material==12u || material==MAT_SNOW || !wet_climate() || rain_wetness<=0.001 || !clear_air(){return 0.0;}
    let rain=clamp(frame.rain,0.0,1.0);
    let retained=clamp(frame.wetness,0.0,1.0);
    if max(rain,retained)<=0.001 {return 0.0;}
    // Dampness changes gradually under thin canopy, but seriously sheltered
    // faces with little skylight receive almost no rain. Roof leakage is an
    // unavoidable limitation of sky-light-only local exposure.
    let open=smoothstep(0.66,0.98,clamp(skylight,0.0,1.0));
    if open<=0.001{return 0.0;}
    let up=max(0.0,clamp(normal.y,-1.0,1.0));
    let side=1.0-abs(clamp(normal.y,-1.0,1.0));
    var windward=0.0;
    var slant=0.0;
    // Horizontal and underside faces do not need wind-direction trigonometry.
    if side>0.02 {
        windward=smoothstep(-0.22,0.80,dot(normal.xz,-wind_dir()));
        slant=clamp(wind_amount*0.44+frame.thunder*0.25,0.0,0.76);
    }
    // Sky-facing horizontal surfaces see more flux. Exposed walls wet from
    // slanted rain; the wind-facing side catches more than the lee, while
    // undersides stay mostly dry. This does not mark vertical faces as pools.
    let orientation=clamp(0.055+0.945*up+side*(0.29+0.46*windward*slant),0.0,1.0);
    // Porous materials retain absorbed moisture longer; smooth leaves and
    // loose sand drain more quickly. Profiles operate on the same global
    // engine wetness, so wetting/drying remain continuous and reversible.
    var exponent=1.05;
    var uptake=0.64;
    var capacity=0.88;
    switch material {
        case 1u,2u,3u,4u,9u: {exponent=1.38;uptake=0.76;capacity=0.82;}
        case 5u: {exponent=1.26;uptake=0.70;capacity=0.93;} // sand
        case 6u: {exponent=0.96;uptake=0.69;capacity=0.98;} // packed/gravel
        case 7u: {exponent=1.08;uptake=0.80;capacity=1.0;} // masonry/pavers
        case 8u: {exponent=0.68;uptake=0.56;capacity=1.0;} // soil/moss/grass
        case 10u: {exponent=0.74;uptake=0.61;capacity=0.95;} // bark/logs
        case 11u: {exponent=0.86;uptake=0.70;capacity=0.99;} // boards/wood
        default: {}
    }
    // Small biome-dependent drying/retention change. Dry and snowy
    // biomes were already excluded by wet_climate(), not painted uniformly.
    let warmth=smoothstep(0.35,1.2,frame.temperature);
    let humidity=clamp(frame.downfall,0.0,1.0);
    let evaporation=mix(1.10,0.85,humidity)+warmth*0.10;
    let old=pow(retained,exponent*evaporation);
    let fresh=rain*min(0.91,uptake+frame.thunder*0.10);
    let mixed=1.0-(1.0-old)*(1.0-fresh);
    return clamp(mixed*open*orientation*capacity*rain_wetness,0.0,1.0);
}
// Diffuse absorption changes actual substrate reflectance in linear light,
// preserving the existing pixel texture and biome tint. Never adds gloss by
// itself. Specular roughness is handled independently by the material stage.
fn wet_absorption(material:u32,wet:f32)->vec3<f32> {
    var absorbed=vec3<f32>(0.79,0.78,0.76);
    switch material {
        case 1u,2u,3u,4u,9u: {absorbed=vec3<f32>(0.82,0.85,0.80);} // cuticle
        case 5u: {absorbed=vec3<f32>(0.66,0.63,0.59);} // wet sand
        case 6u: {absorbed=vec3<f32>(0.70,0.68,0.65);} // packed gravel
        case 7u: {absorbed=vec3<f32>(0.72,0.71,0.70);} // masonry
        case 8u: {absorbed=vec3<f32>(0.60,0.58,0.55);} // soil + moss
        case 10u: {absorbed=vec3<f32>(0.67,0.64,0.61);} // bark
        case 11u: {absorbed=vec3<f32>(0.74,0.72,0.69);} // boards
        default: {}
    }
    return mix(vec3<f32>(1.0),absorbed,clamp(wet,0.0,1.0));
}
fn rain_hash(p: vec2<f32>) -> vec2<f32> {
    // Small wrapped cells avoid large-world precision drift.
    let q=p-floor(p/2048.0)*2048.0;
    return fract(sin(vec2<f32>(dot(q,vec2<f32>(127.1,311.7)),dot(q,vec2<f32>(269.5,183.3))))*43758.5453);
}
fn surface_class(material: u32) -> u32 {
    if material==7u{return 3u;} // masonry/pavers, low permeability
    if material==6u{return 2u;} // packed gravel, sandstone, terracotta
    if material==8u{return 1u;} // permeable soil/mud/grass: scarce pooling
    return 0u;
}
// A deterministic cell hash using bounded integer coordinates. These seeds
// do not depend on camera or rain time, so growing water never reshuffles.
fn puddle_seed(cell:vec2<f32>,level:f32)->vec4<f32> {
    let q=cell+vec2<f32>(level*11.0,level*23.0);
    let wrapped=q-floor(q/2048.0)*2048.0;
    var h=fract(vec4<f32>(wrapped.x,wrapped.y,wrapped.x,wrapped.y)*vec4<f32>(0.1031,0.11369,0.13787,0.1099));
    h+=dot(h,h.wzxy+vec4<f32>(19.19));
    return fract((h.xxyz+h.yzzw)*h.zywx);
}
// Smooth union of overlapping basins. Positive radius means a soft margin
// where adjacent depressions meet, not a clipped square or visible grid.
fn puddle_union(a:f32,b:f32,k:f32)->f32 {
    let h=max(k-abs(a-b),0.0)/k;
    return min(a,b)-h*h*k*0.25;
}
fn basin_mask(world:vec3<f32>,cls:u32)->f32 {
    if !wet_climate() || cls==0u || puddle_amount<=0.001 {return 0.0;}
    let wet=rain_soak();
    if wet<=0.055 {return 0.0;}
    let retention=select(select(0.48,0.76,cls==2u),1.0,cls==3u);
    // Stationary two-scale spatial warp from the existing repeat noise
    // texture (never the animated climate field). Sample once outside the
    // four-cell loop. Fine shoreline erosion is restricted to higher modes.
    let grid=4.8;
    let coarse=textureSampleLevel(weather_cells,weather_cells_sampler,(world.xz/1.18+0.5)/128.0,0.0);
    let warp=(coarse.gb-vec2<f32>(0.5))*0.22;
    var erosion=(coarse.r-0.5)*0.083;
    if summit_quality>=2u {
        let fine=textureSampleLevel(weather_cells,weather_cells_sampler,(world.xz/0.54+vec2<f32>(37.5,19.5))/128.0,0.0);
        erosion=erosion+(fine.a-0.5)*0.032;
    }
    let q=world.xz/grid+warp;
    let root=floor(q);
    let level=floor(world.y+0.01);
    var coverage=0.0;
    var joined=2.0;
    // The four lattice corners around q cover all bounded jittered shapes.
    // Long reach <=~0.83 grid units incl. jitter and roughness, so omitted
    // corners cannot contribute at an integer crossing. Unlike the old mask,
    // a basin is not clipped to the interior of its particular cell.
    for(var i=0u;i<4u;i+=1u) {
        let cell=root+vec2<f32>(f32(i&1u),f32(i>>1u));
        let h=puddle_seed(cell,level);
        let center=cell+(h.xy-vec2<f32>(0.5))*0.26;
        let delta=q-center;
        if dot(delta,delta)>0.90*0.90 {continue;}
        // Variable depression threshold and size; porous grass/soil pools
        // later, smaller and rarer than masonry/pavers.
        let start=0.08+h.w*0.50+(1.0-retention)*0.24;
        let activation=smoothstep(start,start+0.10,wet);
        if activation<=0.001 {continue;}
        let radius=min(0.40,(0.041+0.338*pow(wet,0.82)*retention)*mix(0.52,1.25,h.z)*clamp(puddle_amount,0.0,1.35));
        if radius<0.035 {continue;}
        let angle=h.x*6.2831853+h.w*1.7;
        let axis=vec2<f32>(cos(angle),sin(angle));
        let p=vec2<f32>(dot(delta,axis),dot(delta,vec2<f32>(-axis.y,axis.x)));
        let elongation=mix(1.05,1.58,h.y);
        // A broad elongated main depression and unequal joined side lobes.
        // Lobe centers and axes are fixed, only their radius increases. Early
        // penalties suppress disconnected tiny speckles and guarantee that
        // growth never erases previously inundated positions.
        let a=length(p*vec2<f32>(1.0/elongation,1.0))-radius;
        let side=select(-1.0,1.0,h.z>0.45);
        let b=length(p-vec2<f32>(-0.09,0.17*side))-max(0.0,radius-0.07)*mix(0.68,0.88,h.w)+max(0.0,0.19-radius)*2.4;
        var shape=puddle_union(a,b,0.032);
        if summit_quality>=2u {
            let c=length(p-vec2<f32>(0.20,-0.10*side))-max(0.0,radius-0.08)*mix(0.56,0.76,h.x)+max(0.0,0.20-radius)*2.5;
            shape=puddle_union(shape,c,0.024);
        }
        // Smoothly joined outlines, wetness appears progressively at each
        // fixed depression. A low, narrow edge surrounds a broad solid core.
        let field=shape+erosion;
        let edge=1.0-smoothstep(-0.024,0.022,field);
        coverage=max(coverage,edge*activation);
        // As continuously wet neighbors meet, preserve a shallow neck
        // between them. Shift inactive centers out rather than fade random
        // islands into existence; this keeps growth monotonic.
        let active_distance=field+(1.0-activation)*0.24;
        joined=puddle_union(joined,active_distance,0.048);
    }
    let merged=1.0-smoothstep(-0.024,0.022,joined);
    return clamp(max(coverage,merged),0.0,1.0);
}
// In wet climate only, normalized surface data encodes class + basin mask. In dry climates it remains the previous sand mask.
fn pack_puddle(cls:u32,coverage:f32)->f32 {return f32(cls)*0.25+clamp(coverage,0.0,1.0)*0.20;}
fn puddle_class(data:f32)->u32 {if data<0.24{return 0u;}return u32(clamp(floor(data*4.0+0.0001),0.0,3.0));}
fn puddle_coverage(data:f32)->f32 {let cls=puddle_class(data);if cls==0u{return 0.0;}return clamp((data-f32(cls)*0.25)/0.20,0.0,1.0);}