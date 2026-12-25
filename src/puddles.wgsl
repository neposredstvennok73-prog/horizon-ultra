// SSR shallow puddles: reads pre-translucent world color/depth, never writes a fluid block or a depth buffer.
struct RainScreen {uv:vec2<f32>,depth:f32,valid:bool,}
fn rain_project(p:vec3<f32>)->RainScreen {
    let clip=frame.projection*frame.view*vec4<f32>(p,1.0);
    if clip.w<=0.001{return RainScreen(vec2<f32>(0.0),0.0,false);}
    let ndc=clip.xyz/clip.w;
    let uv=ndc.xy*vec2<f32>(0.5,-0.5)+0.5;
    let valid=all(uv>vec2<f32>(0.003)) && all(uv<vec2<f32>(0.997)) && ndc.z>=0.0 && ndc.z<=1.0;
    return RainScreen(uv,ndc.z,valid);
}
fn rain_texel(uv:vec2<f32>)->vec2<i32> {
    let dims=vec2<f32>(textureDimensions(opaque_depth));
    return vec2<i32>(clamp(uv*dims,vec2<f32>(0.0),dims-vec2<f32>(1.0)));
}
fn rain_opaque_depth(uv:vec2<f32>)->f32 {return textureLoad(opaque_depth,rain_texel(uv),0);}
fn rain_opaque_color(uv:vec2<f32>)->vec3<f32> {return textureLoad(opaque_color,rain_texel(uv),0).rgb;}
fn rain_texel_center(uv:vec2<f32>)->vec2<f32> {
    let size=vec2<f32>(textureDimensions(opaque_depth));
    return (vec2<f32>(rain_texel(uv))+0.5)/size;
}
struct RainBasinSample {valid:bool,height:f32,}
fn basin_neighbor(pos:vec3<f32>,offset:vec2<f32>)->RainBasinSample {
    let neighbor_pos=pos+vec3<f32>(offset.x,0.0,offset.y);
    let projected=rain_project(neighbor_pos);
    if !projected.valid {return RainBasinSample(false,0.0);}
    let d=rain_opaque_depth(projected.uv);
    if d<=0.0 {return RainBasinSample(false,0.0);}
    let hit=view_position(rain_texel_center(projected.uv),d);
    // Only a local visible neighborhood counts: foreground walls and
    // disoccluded distant terrain are not a heightfield measurement.
    if length(hit.xz-neighbor_pos.xz)>0.46 || abs(hit.y-pos.y)>1.65 {
        return RainBasinSample(false,0.0);
    }
    let sample_surface=surface_at(vec2<i32>(clamp(projected.uv*frame.resolution,vec2<f32>(0.0),frame.resolution-vec2<f32>(1.0))));
    if !sample_surface.present || sample_surface.normal.y<0.68 {
        return RainBasinSample(false,0.0);
    }
    return RainBasinSample(true,hit.y-pos.y);
}
fn terrain_basin(pos:vec3<f32>)->f32 {
    // Opposite pairs are needed to distinguish a shallow bowl from a sloping
    // hillside. Flat samples give zero; a nearby curb gives only a small bias.
    if summit_quality==0u || length(pos)>21.0 {return 0.0;}
    let axes=select(2u,4u,summit_quality>=2u);
    var pairs=0.0;
    var enclosure=0.0;
    var sides=0.0;
    var downhill=0.0;
    for(var i=0u;i<axes;i++){
        let a=f32(i)*3.14159265/f32(axes);
        let radius=select(0.82,1.10,i%2u==1u);
        let offset=vec2<f32>(cos(a),sin(a))*radius;
        let left=basin_neighbor(pos,offset);
        let right=basin_neighbor(pos,-offset);
        if !left.valid || !right.valid {continue;}
        let left_up=smoothstep(0.12,0.85,left.height);
        let right_up=smoothstep(0.12,0.85,right.height);
        let downhill_pair=max(smoothstep(0.10,0.58,-left.height),smoothstep(0.10,0.58,-right.height));
        enclosure+=min(left_up,right_up);
        sides+=max(left_up,right_up);
        downhill+=downhill_pair;
        pairs+=1.0;
    }
    if pairs<1.5 {return 0.0;}
    let valid_ratio=pairs/f32(axes);
    let local_bowl=0.85*enclosure/pairs+0.15*sides/pairs;
    let not_slope=1.0-smoothstep(0.0,0.58,downhill/pairs);
    return clamp(local_bowl*not_slope*valid_ratio,0.0,1.0);
}
// Check the *actual* nearby surfaces, not the world-noise mask. A projected
// sample that lies on a different height/vertical face can narrow the water
// core at a curb. Unknown distant/occluded samples do not imply a boundary.
// The broad damp edge is left alone.
fn puddle_bank_risk(pos:vec3<f32>,offset:vec2<f32>)->f32 {
    let bank_point=pos+vec3<f32>(offset.x,0.0,offset.y);
    let projected=rain_project(bank_point);
    if !projected.valid{return 0.0;}
    let depth=rain_opaque_depth(projected.uv);
    if depth<=0.0{return 0.0;}
    let sample_pos=view_position(rain_texel_center(projected.uv),depth);
    let horizontal_error=length(sample_pos.xz-bank_point.xz);
    let footprint=max(0.008,length(pos)*2.0/max(1.0,abs(frame.projection[1][1])*frame.resolution.y));
    let tolerance=min(0.31,0.13+footprint*1.8);
    if horizontal_error>tolerance || length(sample_pos.xz-pos.xz)>0.58 {return 0.0;}
    let sample_texel=vec2<i32>(clamp(projected.uv*frame.resolution,vec2<f32>(0.0),frame.resolution-vec2<f32>(1.0)));
    let neighbor=surface_at(sample_texel);
    let height_jump=smoothstep(0.045+footprint*0.5,0.17+footprint,abs(sample_pos.y-pos.y));
    let vertical_face=select(0.0,1.0-smoothstep(0.57,0.95,neighbor.normal.y),neighbor.present);
    let invalid_pool=select(0.0,1.0,neighbor.present && puddle_class(neighbor.data)==0u);
    let reliability=1.0-smoothstep(tolerance*0.45,tolerance,horizontal_error);
    return max(height_jump,max(vertical_face,invalid_pool))*reliability;
}
fn puddle_bank_support(pos:vec3<f32>,distance:f32)->f32 {
    if summit_quality==0u || distance>=23.0 {return 1.0;}
    let reach=select(0.14,0.20,summit_quality>=2u);
    let axes=array<vec2<f32>,4>(vec2<f32>(1.0,0.0),vec2<f32>(-1.0,0.0),vec2<f32>(0.0,1.0),vec2<f32>(0.0,-1.0));
    var risk=0.0;
    for(var i=0u;i<4u;i+=1u){
        let near=puddle_bank_risk(pos,axes[i]*reach);
        risk=max(risk,near);
    }
    // Keep the edge narrow and continuous as visibility becomes coarser.
    let fade=1.0-smoothstep(12.0,23.0,distance);
    return clamp(1.0-risk*fade*0.94,0.0,1.0);
}
struct RainRipple {slope: vec2<f32>, ring: f32,}
fn ripple_cell(world:vec2<f32>,offset:vec2<f32>,speed:f32)->RainRipple {
    let q=world/0.82+offset;
    let id=floor(q);let local=fract(q);
    let hash=rain_hash(id+offset*7.0);
    let center=vec2<f32>(0.30)+hash*0.40;
    let phase=fract(weather_time()*speed+hash.x*7.1+hash.y*3.6);
    let d=(local-center)*0.82;
    let distance=length(d);
    let radius=0.022+phase*0.21;
    let width=0.012+phase*0.015;
    let x=(distance-radius)/width;
    let ring=exp(-x*x)*(1.0-phase)*(1.0-phase)*smoothstep(0.0,0.09,phase);
    let gradient=d/max(distance,0.001) * x * ring;
    return RainRipple(gradient,ring);
}
fn water_ripples(world:vec2<f32>)->RainRipple {
    if frame.rain<=0.015 || ripple_amount<=0.001{return RainRipple(vec2<f32>(0.0),0.0);}
    let a=ripple_cell(world,vec2<f32>(0.0),1.4);
    let b=ripple_cell(world,vec2<f32>(0.43,0.67),1.1);
    let weight=clamp(frame.rain*ripple_amount,0.0,2.0);
    return RainRipple((a.slope+b.slope*0.67)*weight*0.058,clamp((a.ring+b.ring*0.72)*weight,0.0,1.0));
}
struct RainReflection {color:vec3<f32>,confidence:f32,}
fn reflected_sky(direction:vec3<f32>)->vec3<f32> {
    let sky=max(frame.sky_color,vec3<f32>(0.0));
    let horizon=1.0-smoothstep(0.0,0.55,max(0.0,direction.y));
    let native_color = mix(sky,max(frame.fog_color,vec3<f32>(0.0)),horizon*0.70);
    // Only the existing puddle water mask reaches this path. Keep 0.5.3
    // transparency/shape, but share the new analytic sky spectrum with water.
    return mix(native_color,linear_color(atmosphere_clear_radiance(direction)),clamp(sky_style,0.0,1.0));
}
// SSR uses real visible world geometry and returns confidence separately;
// no arbitrary sky pixels or ray crossings are promoted into a puddle mirror.
fn rain_ray_fraction(f:f32,w0:f32,w1:f32)->f32 {
    return f*w0/max(0.00001,(1.0-f)*w1+f*w0);
}
fn reflection_on_ground(pos:vec3<f32>,normal:vec3<f32>,ray:vec3<f32>)->RainReflection {
    let direction=normalize(reflect(ray,normal));
    let fallback=reflected_sky(direction);
    if !puddle_reflections || summit_quality==0u || direction.y<=0.024 {
        return RainReflection(fallback,0.0);
    }
    let ray_weight=smoothstep(0.024,0.18,direction.y)*(1.0-smoothstep(20.0,45.0,length(pos)));
    if ray_weight<0.025 {return RainReflection(fallback,0.0);}
    let origin=pos+normal*0.045+direction*0.065;
    let max_reach=select(select(16.0,24.0,summit_quality>=2u),34.0,summit_quality>=3u);
    let w0=(frame.projection*frame.view*vec4<f32>(origin,1.0)).w;
    let w1=(frame.projection*frame.view*vec4<f32>(origin+direction*max_reach,1.0)).w;
    if w0<=0.01 || w1<=0.01 {return RainReflection(fallback,0.0);}
    let start=rain_project(origin);
    if !start.valid {return RainReflection(fallback,0.0);}
    let start_depth=rain_opaque_depth(start.uv);
    var front_seen=start_depth<=0.0 || start_depth<=start.depth;
    var previous=0.0;
    let steps=select(select(7u,11u,summit_quality>=2u),select(15u,19u,summit_quality>=4u),summit_quality>=3u);
    let size=vec2<f32>(textureDimensions(opaque_depth));
    for(var i=1u;i<=steps;i++){
        let frac=f32(i)/f32(steps);
        let t=max_reach*rain_ray_fraction(frac,w0,w1);
        let projected=rain_project(origin+direction*t);
        if !projected.valid {break;}
        let d=rain_opaque_depth(projected.uv);
        let behind=d>0.0 && d>projected.depth;
        if behind && front_seen {
            var lo=previous;
            var hi=t;
            let refinements=select(4u,5u,summit_quality>=3u);
            for(var j=0u;j<refinements;j++){
                let mid=(lo+hi)*0.5;
                let pr=rain_project(origin+direction*mid);
                if !pr.valid {return RainReflection(fallback,0.0);}
                let dd=rain_opaque_depth(pr.uv);
                if dd>0.0 && dd>pr.depth {hi=mid;} else {lo=mid;}
            }
            let hit=rain_project(origin+direction*hi);
            if !hit.valid {return RainReflection(fallback,0.0);}
            let hd=rain_opaque_depth(hit.uv);
            if hd<=0.0 {return RainReflection(fallback,0.0);}
            let hp=view_position(rain_texel_center(hit.uv),hd);
            let relative=hp-origin;
            let ray_t=dot(relative,direction);
            if ray_t<=0.10 || ray_t>max_reach || hp.y<pos.y-0.065 {
                return RainReflection(fallback,0.0);
            }
            let footprint=max(0.008,length(hp)*2.0/max(1.0,abs(frame.projection[1][1])*size.y));
            let residual=length(relative-direction*ray_t);
            let along=abs(ray_t-hi);
            let trust=(1.0-smoothstep(0.045+footprint*0.8,0.13+footprint*1.6,residual))*
                      (1.0-smoothstep(0.125+footprint,0.37+footprint*3.0,along));
            if trust<0.01 {return RainReflection(fallback,0.0);}
            // A single real depth-matching_depth bilinear color reconstruction only
            // for a validated hit. No redundant screen marches.
            let pix=hit.uv*size-0.5;
            let f=fract(pix);
            let base=vec2<i32>(floor(pix));
            var color_sum=vec3<f32>(0.0);
            var coverage=0.0;
            for(var k=0;k<4;k++){
                let ofs=vec2<i32>(k%2,k/2);
                let cell=clamp(base+ofs,vec2<i32>(0),vec2<i32>(size)-vec2<i32>(1));
                let z=textureLoad(opaque_depth,cell,0);
                if z<=0.0 {continue;}
                let uv=(vec2<f32>(cell)+0.5)/size;
                let sample_point=view_position(uv,z);
                let matching_depth=1.0-smoothstep(0.06+footprint*1.4,0.22+footprint*3.0,length(sample_point-hp));
                let w=select(vec2<f32>(1.0)-f,f,ofs==vec2<i32>(1));
                let weight=w.x*w.y*matching_depth;
                color_sum+=textureLoad(opaque_color,cell,0).rgb*weight;
                coverage+=weight;
            }
            if coverage<0.10 {return RainReflection(fallback,0.0);}
            let edge=min(min(hit.uv.x,1.0-hit.uv.x),min(hit.uv.y,1.0-hit.uv.y));
            let confidence=ray_weight*trust*smoothstep(0.0,0.12,edge)*
                 (1.0-smoothstep(max_reach*0.55,max_reach,ray_t))*smoothstep(0.10,0.74,coverage);
            return RainReflection(mix(fallback,color_sum/coverage,confidence),confidence);
        }
        front_seen=!behind;
        previous=t;
    }
    return RainReflection(fallback,0.0);
}
// A tiny brief contact crown on exposed ground (no expanding white ring).
// Separate native HMOD rain particles still provide real terrain impacts.
fn ground_impact(world:vec2<f32>,offset:vec2<f32>)->f32 {
    let q=world/0.74+offset;
    let id=floor(q);
    let h=rain_hash(id+offset*18.1);
    let phase=fract(weather_time()*0.94+h.x*9.3+h.y*4.1);
    if phase>0.12{return 0.0;}
    let t=phase/0.12;
    let c=vec2<f32>(0.22)+h*0.56;
    let d=length((fract(q)-c)*0.74);
    let width=mix(0.018,0.033,t);
    let crown=exp(-pow(d/max(width,0.001),2.0));
    return crown*smoothstep(0.0,0.14,t)*(1.0-smoothstep(0.18,0.92,t));
}
fn rain_puddles(input:PostInput,pos:vec3<f32>,distance:f32,ray:vec3<f32>,surface:SurfaceData,base:vec3<f32>)->vec3<f32> {
    if !wet_climate() || !surface.present || surface.normal.y<0.96 || distance<0.35 || distance>70.0 {return base;}
    // Class marker is written only on eligible opaque upward exposed terrain.
    // A wall, roofed floor, ordinary wet surface or non-pooling class remains
    // outside the water core no matter what the procedural noise says.
    let cls=puddle_class(surface.data);
    if cls==0u{return base;}
    let world=pos+frame.camera_position;
    let wet=rain_soak();
    let primary=clamp(puddle_coverage(surface.data),0.0,1.0);
    let fade=1.0-smoothstep(45.0,70.0,distance);
    var pool=primary*fade;
    var bowl=0.0;
    if puddle_amount>0.001 && wet>0.24 && cls>=2u && distance<21.0 && primary>0.10 {
        bowl=terrain_basin(pos);
        let support=smoothstep(0.10,0.46,primary);
        let local=bowl*smoothstep(0.24,0.77,wet)*support*min(1.0,puddle_amount);
        pool=clamp(primary+(1.0-primary)*local*0.22,0.0,1.0)*fade;
    }
    if puddle_amount<=0.001 || wet<=0.025 {pool=0.0;}
    let damp=smoothstep(0.012,0.46,pool);
    // Narrow the coherent water body near real terrain steps without removing
    // the damp stain. No arbitrary new pool is created from a zero mask.
    let core_mask=smoothstep(0.35,0.78,pool);
    var bank=1.0;
    if core_mask>0.002 {bank=puddle_bank_support(pos,distance);}
    let core=core_mask*bank;
    // On bare damp terrain, a tiny short-lived relative contact sparkle,
    // not a billboard or a large bright ring. Fades out inside actual water.
    var substrate=max(base,vec3<f32>(0.0))*(1.0-0.05*damp);
    if frame.rain>0.035 && ripple_amount>0.001 && distance<19.0 && core<0.40 {
        let splash_fade=(1.0-smoothstep(8.0,19.0,distance))*smoothstep(0.14,0.65,frame.rain);
        let splash=(ground_impact(world.xz,vec2<f32>(0.0))+ground_impact(world.xz,vec2<f32>(0.43,0.58))*0.48)*
            splash_fade*min(1.0,ripple_amount)*(1.0-smoothstep(0.04,0.40,core));
        substrate+=min(substrate,vec3<f32>(0.62))*splash*0.12;
    }
    if core<=0.002{return substrate;}

    // Wetness-dependent physical shading of the existing substrate. No
    // replacement blue/grey decal: every pixel begins with its real scene
    // color, attenuated by a shallow optical path and wet-interface loss.
    let close_ripple=1.0-smoothstep(14.0,31.0,distance);
    let ripple=water_ripples(world.xz);
    let calm=textureSampleLevel(weather_cells,weather_cells_sampler,(world.xz/1.1+0.5)/128.0,0.0).gb-vec2<f32>(0.5);
    let wave=vec3<f32>(ripple.slope.x+calm.x*0.030,0.0,ripple.slope.y+calm.y*0.030);
    let normal=normalize(surface.normal+wave*core*close_ripple);
    let facing=clamp(dot(normal,-ray),0.0,1.0);
    let fresnel=0.02+0.98*pow(1.0-facing,5.0);
    // Shallow local depth in block units, slightly deeper in measured bowls.
    // The weakly chromatic absorption avoids an artificial sky-colored film;
    // rough texture and individual paver joints remain visible from above.
    let depth=mix(0.010,0.048,smoothstep(0.40,1.0,pool))*(1.0+0.30*bowl);
    let optical_path=depth/max(0.30,facing);
    let transmittance=exp(-vec3<f32>(2.6,2.25,2.05)*optical_path);
    let wet_interface=1.0-0.13*smoothstep(0.15,0.90,wet);
    var body=substrate*transmittance*wet_interface;
    if puddle_reflections {
        let reflected=reflection_on_ground(pos,normal,ray);
        let mirror=ultra_rt_reflect(pos,surface.normal,reflect(ray,normal),reflected.color,48.0);
        // Schlick reflectance: .02 at normal incidence, stronger only at
        // grazing angles. Small roughness lowers the coherent image; cap
        // avoids an opaque horizon decal on these very shallow pools.
        let roughness=mix(0.22,0.095,smoothstep(0.38,0.98,pool));
        let reflectance=min(0.72,fresnel*(1.0-roughness*0.38));
        body=body*(1.0-reflectance)+clamp(mirror,vec3<f32>(0.0),vec3<f32>(2.0))*reflectance;
    }
    // Subtle directional specular crest: ripples affect the normal and
    // therefore the real reflection. No global additive white ring.
    let light=normalize(frame.light_direction);
    let specular=pow(max(dot(reflect(-light,normal),-ray),0.0),96.0);
    let direct=direct_light();
    let crest=ripple.ring*close_ripple*specular*0.018;
    body+=linear_color(direct)*crest;
    return mix(substrate,body,core);
}
