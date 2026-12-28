// Native per-material micro-surface. No geometry displacement or fake extra texture pack.
// When LabPBR maps are present use the actual normal/smoothness data. Otherwise derive
// restrained relief from neighboring texel luminance of the player's existing block sprite.
fn detail_enabled(input:MaterialInput)->bool {
    if summit_quality==0u || material_detail<=0.001 || input.translucent || input.fluid!=0u {return false;}
    let m=input.material;
    return m==5u || m==6u || m==7u || m==8u || m==10u;
}
fn detail_fade(p:vec3<f32>)->f32 {
    let reach=select(select(20.0,30.0,summit_quality>=2u),select(40.0,54.0,summit_quality>=4u),summit_quality>=3u);
    return (1.0-smoothstep(reach*0.72,reach,length(p)))*clamp(material_detail,0.0,1.5);
}
fn detail_luma(c:vec3<f32>)->f32 {return dot(c,vec3<f32>(0.2126,0.7152,0.0722));}
fn material_diffuse(input:MaterialInput,base:vec3<f32>)->vec3<f32> {
    if !detail_enabled(input) {return base;}
    let fade=detail_fade(input.position);
    if fade<0.002 {return base;}
    let m=input.material;
    let y=detail_luma(base);
    // Material-specific contrast from the EXISTING sprite: loose grains
    // remain soft, masonry and bark retain pores/strata, grass/soil organic.
    let gain=select(select(select(0.07,0.11,m==8u),0.15,m==10u),0.18,m==7u);
    let local=clamp(1.0+(y-0.45)*gain*fade,0.91,1.09);
    return base*local;
}
fn material_normal(input:MaterialInput)->vec3<f32> {
    let n=input.normal;
    if !detail_enabled(input){return n;}
    let fade=detail_fade(input.position);if fade<0.002{return n;}
    let t0=input.tangent.xyz;let t=t0-n*dot(t0,n);if dot(t,t)<0.01{return n;}
    let tangent=normalize(t);let bitangent=normalize(cross(n,tangent))*select(-1.0,1.0,input.tangent.w>=0.0);
    var xy:vec2<f32>;
    if block_pbr_maps(){
        let map=block_normal_map(input.uv).rg*2.0-1.0;
        xy=clamp(map,vec2<f32>(-0.92),vec2<f32>(0.92))*min(1.0,fade*0.85);
    }else{
        let texel=1.0/max(block_texture_size(),vec2<f32>(1.0));
        let lod=max(block_texture_lod(),0.0);
        let resolved=1.0-smoothstep(1.2,3.6,lod);
        if resolved<=0.001{return n;}
        let u=clamp(input.uv,texel*0.5,vec2<f32>(1.0)-texel*0.5);
        let dx=vec2<f32>(texel.x,0.0);let dy=vec2<f32>(0.0,texel.y);
        let lo=texel*0.5;let hi=vec2<f32>(1.0)-lo;
        let xp=detail_luma(block_texture_level(clamp(u+dx,lo,hi),lod).rgb);
        let xm=detail_luma(block_texture_level(clamp(u-dx,lo,hi),lod).rgb);
        let yp=detail_luma(block_texture_level(clamp(u+dy,lo,hi),lod).rgb);
        let ym=detail_luma(block_texture_level(clamp(u-dy,lo,hi),lod).rgb);
        // Cohesive stone grain/log pores, softer on soil and sand; never invent smooth geometry.
                let strength=select(select(select(0.18,0.25,input.material==8u),0.37,input.material==10u),0.42,input.material==7u);
        let anisotropy=select(vec2<f32>(1.0),vec2<f32>(1.0,0.58),input.material==10u);
        let relief=select(1.0,1.30,frame.eye_in==0u && (input.material==7u || input.material==8u || input.material==10u));
        let bound=select(0.16,0.20,relief>1.0);
        xy=clamp(-vec2<f32>(xp-xm,yp-ym)*anisotropy*strength*fade*resolved*relief,vec2<f32>(-bound),vec2<f32>(bound));
    }
    let z=sqrt(max(0.10,1.0-dot(xy,xy)));
    return normalize(n*z+tangent*xy.x+bitangent*xy.y);
}
struct MaterialOptics{rough:f32,f0:f32,}
fn wet_foliage(m:u32)->bool {return (m>=1u && m<=4u) || m==9u;}
fn leaf_beads(input:MaterialInput)->f32 {
    // A stable world-space patch of cuticle water, not a white decal or
    // animated mask. Fade away before sub-texel details can shimmer.
    if summit_quality<2u || input.material!=1u {return 0.0;}
    let reach=1.0-smoothstep(5.0,12.0,length(input.position));
    if reach<0.001 {return 0.0;}
    let world=input.position+frame.camera_position;
    let face=abs(input.normal);
    var coord=world.xz;
    var plane=world.y;
    if face.y<max(face.x,face.z) {
        coord=select(world.xy,world.zy,face.x>face.z);
        plane=select(world.z,world.x,face.x>face.z);
    }
    let p=coord*3.8;let cell=floor(p);
    let h=rain_hash(cell+floor(plane+0.01)*vec2<f32>(3.7,9.1));
    let center=vec2<f32>(0.34)+h*0.32;
    let near=length((fract(p)-center)*vec2<f32>(1.0,0.84));
    return (1.0-smoothstep(0.13,0.28,near))*smoothstep(0.20,0.73,h.x)*reach;
}
fn wet_roughness(m:u32,beads:f32)->f32 {
    // Porous grains never become smooth mirrors. Coherent masonry, cuticle,
    // and finished boards acquire smoother films; bark remains textured.
    switch m {
        case 1u:{return 0.38-0.075*beads;}
        case 2u,3u,4u,9u:{return 0.52;}
        case 5u:{return 0.78;}
        case 6u:{return 0.52;}
        case 7u:{return 0.34;}
        case 8u:{return 0.65;}
        case 10u:{return 0.47;}
        case 11u:{return 0.38;}
        default:{return 0.68;}
    }
}
fn wet_spec_weight(m:u32)->f32 {
    switch m {
        case 1u:{return 1.00;}
        case 2u,3u,4u,9u:{return 0.65;}
        case 5u:{return 0.19;}
        case 6u:{return 0.59;}
        case 7u:{return 0.88;}
        case 8u:{return 0.36;}
        case 10u:{return 0.67;}
        case 11u:{return 0.85;}
        default:{return 0.36;}
    }
}
fn material_optics(input:MaterialInput,wet:f32)->MaterialOptics {
    let m=input.material;
    // Dry defaults match the original material-detail implementation;
    // foliage and new boards did not previously cast dry detail glints.
    var rough=0.90;
    if m==5u {rough=0.95;}
    if m==6u {rough=0.84;}
    if m==7u {rough=0.70;}
    if m==8u {rough=0.89;}
    if m==10u {rough=0.79;}
    if wet_foliage(m) {rough=select(0.83,0.74,m==1u);}
    if m==11u {rough=0.78;}
    var f0=select(0.035,0.045,m==7u);
    // No PBR map work at Potato. Existing dry detail samples unchanged;
    // wet opaque materials may use their actual optional LabPBR map.
    if summit_quality>0u && (detail_enabled(input) || wet>0.001) {
        if block_pbr_maps(){
            let spec=block_specular_map(input.uv);
            if dot(spec,spec)>0.0001{
                rough=clamp(1.0-spec.r,0.20,0.98);
                f0=select(clamp(spec.g,0.025,0.14),0.10,spec.g>=230.0/255.0);
            }
        }
    }
    if wet<=0.001 {return MaterialOptics(rough,f0);}
    let film=clamp(wet,0.0,1.0);
    let beads=leaf_beads(input);
    // Preserve an already smoother authored surface; don't "polish" sand
    // into stone. Water dielectric F0 is low: contrast comes from roughness
    // and directional reflection rather than boosted white reflectance.
    let target_rough=min(rough,wet_roughness(m,beads*film));
    rough=mix(rough,target_rough,film);
    f0=mix(f0,select(0.036,0.043,wet_foliage(m)||m==7u||m==11u),film*0.75);
    return MaterialOptics(clamp(rough,0.20,0.98),clamp(f0,0.025,0.14));
}
fn wet_sky_glint(input:MaterialInput,n:vec3<f32>,v:vec3<f32>,optics:MaterialOptics,wet:f32)->vec3<f32> {
    if wet<=0.001 {return vec3<f32>(0.0);}
    let nv=clamp(dot(n,v),0.0,1.0);
    if nv<=0.001 {return vec3<f32>(0.0);}
    let r=reflect(-v,n);
    // Approximate the fraction of the rough reflection lobe which sees the
    // upper hemisphere. Native skylight supplies actual exposure; no nearby
    // building, tree or ground is fabricated as a specular reflection.
    let rough=optics.rough;
    let hemisphere=smoothstep(-rough*0.48,0.14+rough*0.43,r.y);
    if hemisphere<=0.001 {return vec3<f32>(0.0);}
    let sky_access=smoothstep(0.35,0.94,input.light.y);
    let directional=0.67+0.33*smoothstep(0.02,0.84,r.y);
    let f=optics.f0+(max(optics.f0,1.0-rough)-optics.f0)*pow(1.0-nv,5.0);
    let k=rough*rough*0.24;
    let g=nv/max(nv*(1.0-k)+k,0.001);
    let lobe=0.27+0.66*(1.0-rough);
    // Sky radiance is actual engine-provided linear color, not brightened
    // ambient color or a fabricated sun. Geometry and weather bound it.
    let sky=max(frame.sky_color,vec3<f32>(0.0));
    let energy=clamp(wet*wet_spec_weight(input.material)*hemisphere*directional*sky_access*g*f*lobe,0.0,0.125);
    return min(sky,vec3<f32>(1.0))*energy;
}
fn material_glint(input:MaterialInput,n:vec3<f32>,light_energy:vec3<f32>,wet:f32)->vec3<f32> {
    let detail=detail_enabled(input);
    let eligible=!input.translucent && input.fluid==0u && input.emission<=0.001 && input.material!=12u && input.material!=MAT_SNOW;
    let moisture=select(0.0,clamp(wet,0.0,1.0),eligible);
    let dry_fade=select(0.0,detail_fade(input.position),detail);
    let wet_reach=1.0-smoothstep(44.0,76.0,length(input.position));
    let wet_fade=moisture*wet_reach*wet_spec_weight(input.material);
    let fade=max(dry_fade,wet_fade);
    if fade<0.002 {return vec3<f32>(0.0);}
    if dot(input.position,input.position)<0.000001 {return vec3<f32>(0.0);}
    let v=normalize(-input.position);
    let nv=max(dot(n,v),0.0);
    if nv<0.002 {return vec3<f32>(0.0);}
    let optics=material_optics(input,moisture);
    let ambient=wet_sky_glint(input,n,v,optics,moisture)*wet_reach;
    // Potato retains only the cheap broad environment lobe, without GGX
    // direct-light evaluation, normal maps, bead fields or additional rays.
    if summit_quality==0u {return ambient;}
    var direct=vec3<f32>(0.0);
    let l=frame.light_direction/max(length(frame.light_direction),0.001);
    let nl=max(dot(n,l),0.0);
    if nl>=0.002 && dot(l+v,l+v)>0.000001 {
        let halfv=normalize(l+v);
        let nh=max(dot(n,halfv),0.0);let vh=max(dot(v,halfv),0.0);
        let a=optics.rough*optics.rough;let a2=a*a;
        let den=1.0+nh*nh*(a2-1.0);
        let D=a2/max(3.14159265*den*den,0.0001);
        let k=(optics.rough+1.0)*(optics.rough+1.0)/8.0;
        let G=(nl/max(nl*(1.0-k)+k,0.001))*(nv/max(nv*(1.0-k)+k,0.001));
        let F=optics.f0+(1.0-optics.f0)*pow(1.0-vh,5.0);
        let brdf=D*G*F/max(4.0*nl*nv,0.001);
        // Solar/moon term already includes the actual shadowed light.
        direct=linear_color(light_energy)*min(0.085,brdf*nl*0.48)*fade;
    }
    // Overcast direct light can be weak; the finite rough sky lobe survives.
    // No extra SSR/RT or ray march, even at Cinematic.
    return direct+ambient;
}
