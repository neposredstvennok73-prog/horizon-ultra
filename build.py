"""Build two deterministic native Horizon 0.2 packs, no executable changes or native DLL."""
from pathlib import Path
import hashlib, json, re, tomllib, zipfile, copy
root=Path(__file__).resolve().parent;src=root/'src'
pol=tomllib.loads((root/'polaris-template.toml').read_text('utf8'));rain=tomllib.loads((root/'rain-template.toml').read_text('utf8'))
OMIT={'weather_quality','front_demo','freeze_weather','storm_demo','disable_precipitation'}
def scalar(x):
 if isinstance(x,bool):return 'true' if x else 'false'
 if isinstance(x,str):return json.dumps(x,ensure_ascii=False)
 if isinstance(x,list):return '['+', '.join(scalar(v) for v in x)+']'
 if isinstance(x,(int,float)):return str(x)
 raise TypeError(x)
def manifest(d):
 rows=[]
 for k,v in d.items():
  if isinstance(v,dict) or isinstance(v,list) and v and isinstance(v[0],dict):continue
  rows.append(k+' = '+scalar(v))
 for k,v in d.items():
  if isinstance(v,dict):rows+=['',f'[{k}]']+[i+' = '+scalar(x) for i,x in v.items()]
  elif isinstance(v,list) and v and isinstance(v[0],dict):
   for entry in v: rows+=['',f'[[{k}]]']+[i+' = '+scalar(x) for i,x in entry.items()]
 return '\n'.join(rows)+'\n'
def build(rt):
 d=copy.deepcopy(pol);d.update(id='horizon_ultra_weather'+('_rt' if rt else ''),name='Horizon Ultra Weather R22 Beta '+('RT Experimental' if rt else 'Raster'),version='0.8.0',description='R22 beta: layered skies, dynamic weather appearance, wet materials, depth-aware water, underwater optics, and local emissive glow. Shader only; no companion climate or precipitation mod. '+('Experimental hardware ray-query variant, exact R22 not natively requalified.' if rt else 'Exact R22 Raster tested on RTX 3060 Ti Vulkan; other GPUs not certified.'),post_opaque=True,authors=['Zetnik','Astra / Kontur','hildlabs (Daybreak)'],license='LicenseRef-Horizon-Ultra-Weather-NC-1.0')
 d['shared']=['common.wgsl','fronts.wgsl','wet_shared.wgsl',('wow_options.wgsl' if rt else 'wow_options_raster.wgsl'),'atmosphere.wgsl','celestial.wgsl','skydome.wgsl'];d['textures']+=copy.deepcopy(rain['textures'])
 # Native shadow map alpha cutouts. Leaf sprites are no longer forced to
 # cast opaque cubes: actual gaps can illuminate ground/canopy.
 d['shadow'].pop('solid_materials',None)
 d['sky']['name']='Sky 0.6: layered atmosphere and regional clouds';d['material']['name']='Integrated lighting, water and wet terrain';d['vertex']['name']='Climate gusts and water waves';d['weather']=copy.deepcopy(rain['weather']);d['post'][-1]['name']='Climate, puddles, lighting and atmosphere';d['budget']={'gpu_ms':12.0 if rt else 7.0}
 helper='rt_on.wgsl' if rt else 'rt_off.wgsl';d['material']['files']=[helper,'lighting.wgsl','aquatic_optics.wgsl','water.wgsl','material_detail.wgsl']
 d['post'][-1]['files']=[helper,'puddles.wgsl','rain_mist.wgsl','gi_resolve.wgsl','aquatic_optics.wgsl',('water_exit_rt_on.wgsl' if rt else 'water_exit_rt_off.wgsl')]
 d['post'].insert(-1,{'file':'post/volumetric.wgsl','files':['aquatic_optics.wgsl'],'name':'World-space shadowed volumetric light','output':'ultra_volume','scale':0.25})
 gi={'file':'rt_gi_on.wgsl' if rt else 'rt_gi_off.wgsl','name':'Hardware ray-query diffuse/contact' if rt else 'Raster diffuse fallback','output':'rt_indirect','scale':0.5}
 if rt:gi['files']=[helper]
 d['post'].insert(-1,gi)
 # Documented kept-view texture; one compute invocation per frame, no
 # accumulated RGB image and no alteration to the existing post chain.
 d['resource']=[{'name':'eye_adapt_state','format':'rgba16float','size':[1,1],'keep':'view'}]
 d['post'].insert(-1,{'file':'post/eye_adaptation.wgsl','name':'View-metered eye adaptation','compute':True,'dispatch':[1,1,1],'workgroup':[1,1,1],'reads':['eye_adapt_state_previous'],'writes':['eye_adapt_state']})
 d['post'][-1]['reads']=['eye_adapt_state']
 if rt:d['ray_tracing']={}
 # 1..4 flora; Rain 5 sand/6 packed/7 masonry/8 soil; 9 vines; 10 log.
 pmat={o['id']:o for o in d['materials']};rmat={o['id']:copy.deepcopy(o) for o in rain['materials']};merged=[]
 for i in range(1,5):merged.append({'id':i,'sprites':list(dict.fromkeys(pmat[i]['sprites']+rmat[i]['sprites']))})
 for i in range(5,9):merged.append(rmat[i]);
 merged[-1]['sprites']+=['block/moss_block','block/moss_carpet','block/grass_block_side','block/podzol_side']
 merged += [{'id':9,'sprites':pmat[5]['sprites']},{'id':10,'sprites':['block/*_log','block/*_log_top']}]
 # Exposed timber has its own optical response. Snow, ice and glass are
 # explicitly excluded from ordinary rain wetting; former IDs remain intact.
 merged += [
  {'id':11,'sprites':['block/*_planks','block/*_wood','block/bamboo_mosaic']},
  {'id':12,'sprites':['block/snow','block/powder_snow','block/ice','block/packed_ice','block/blue_ice','block/frosted_ice_*','block/glass','block/glass_pane_top','block/*_stained_glass','block/*_stained_glass_pane_top','block/tinted_glass']},
 ]
 # Native bamboo stem only. Other bamboo leaves already match *_leaves.
 # Exact sprite avoids plank/log/processed bamboo remap.
 merged.append({'id':13,'sprites':['block/bamboo_stalk']})
 d['materials']=merged
 # Readable common pages. Remove diagnostic-only overrides from release (actual weather command handles demos).
 d['options']=[o for o in d['options']]+[copy.deepcopy(o) for o in rain['options'] if o['id'] not in OMIT]
 q=next(o for o in d['options'] if o['id']=='summit_quality');q['name']='Overall quality';q['values']=['Potato','Balanced','High','Ultra','Cinematic'];q['default']='High';q['description']='Potato: inexpensive raster; Balanced: soft lighting; High: detailed clouds/water; Ultra: dense effects; Cinematic: highest shadow, cloud, volume and hardware bounce budgets.'
 for o in d['options']:
  natural={'sun_strength': 0.94, 'ambient_strength': 0.98, 'block_light_strength': 1.0, 'canopy_light': 0.88, 'exposure': 0.91, 'contrast': 0.025, 'saturation': 0.88, 'bloom': 0.065, 'god_rays': 0.55, 'sun_glare': 0.1, 'haze': 0.30, 'valley_mist': 0.68}
  if o['id'] in natural:o['default']=natural[o['id']]
  if o['id']=='motion_blur':o['default']=0.0
  if o['id']=='aurora':
   o['default']=True; o['description']='Rare auroral activity in cold snowy regions on clear dark nights, softly fading in and out.'
  if o['id']=='meteors':o['description']='Rare deterministic shooting stars during clear nights; not an always-on effect.'
  if o['id']=='starlight':o['description']='World-oriented rotating star field and structured Milky Way.'
  if o['id']=='moonlight':o['description']='Lunar phase and cool directional night light outdoors.'
  if o['id']=='god_rays':o['description']='Geometry-shadowed nearby shafts and cloud-shadow crepuscular rays in the actual sky. Potato disables both.'
  if o['id']=='water_optics':o['description']='Depth-dependent underwater absorption, animated focusing and shadow-tested solar shafts. Zero leaves basic engine water fog.'
  if o['id']=='water_clarity':o['description']='Optical visibility through water: shallow substrates retain their detail and deeper water absorbs red light first.'
  if o['id']=='sky_style':o['description']='Blend the spectral sky with the native sky.'
  if o['id']=='cloud_relief':o['description']='Volume shape, light scattering and illuminated edges.'
  if o['id']=='cloud_cover':o['description']='Main cloud amount plus high ice-cloud layers. Zero clears both.'
  if o['id']=='cloud_amount':o['name']='Weather front cloud density'
  if o['id']=='rain_wetness':o['description']='Rain wetting of exposed stone, soil, timber and foliage; smooth engine wetness and material response, sheltered areas dry. Separate from puddle amount.'
  if o['id']=='rain_detail':o['description']='Native raindrop depth and gust variation.'
  if o['id']=='wind_amount':o['description']='Climate gust strength, combined with plant wave strength.'
 d['options'] += [
  {'id':'volume_reach','name':'Volumetric light reach','description':'World-space geometry-shadowed volume, in blocks.','type':'float','min':16.0,'max':96.0,'step':8.0,'default':64.0},
  {'id':'bounce_strength','name':'Ray diffuse and contact depth','description':'Hardware one-bounce near diffuse tint / contact AO. Zero costs no rays.','type':'float','min':0.0,'max':1.5,'step':0.1,'default':0.65},
  {'id':'material_detail','name':'Surface micro-detail','description':'Real LabPBR normal maps when available; otherwise local sprite relief and roughness.','type':'float','min':0.0,'max':1.5,'step':0.1,'default':0.78}]
 d['options'].append({'id':'vegetation_softness','name':'Vegetation light softness','description':'Optional material-local compression of strong direct/wet highlights on native foliage and bamboo stalk, with modest real-shadow form in the middle canopy. Recommended 0.60, zero preserves original lighting. No texture, alpha, geometry or global contrast changes.','type':'float','min':0.0,'max':1.0,'step':0.05,'default':0.0})
 d['options'].append({'id':'natural_light','name':'Natural foliage and sun','description':'Selective excessive-green pigment compression and gentle contrast from actual sun visibility. Zero preserves baseline. Recommended 0.60. No global exposure or saturation change.','type':'float','min':0.0,'max':1.0,'step':0.05,'default':0.0})
 d['options'].append({'id':'natural_sky_light','name':'Natural golden cloud light','description':'Optional directional low-sun cloud lighting, only along existing illuminated density paths on High or above. Zero preserves baseline. Recommended 0.60; leaves the clear sky and cloud opacity unchanged.','type':'float','min':0.0,'max':1.0,'step':0.05,'default':0.0})
 d['options'].append({'id':'distance_atmosphere','name':'Distant aerial overlap balance','description':'Optional reduction of duplicate material/composite aerial veil on actual opaque outdoor terrain only in the intermediate native fog range. Recommended 0.65; zero unchanged. Does not blur terrain, alter clear sky, storms or far clip.','type':'float','min':0.0,'max':1.0,'step':0.05,'default':0.0})
 d['options'].append({'id':'distant_light_balance','name':'Distant terrain sunlight balance','description':'Optional attenuation of enhanced terrain sun response only beyond the actual shadow map and at least 80 blocks. Recommended 0.70. Zero preserves existing lighting. No exposure or haze change.','type':'float','min':0.0,'max':1.0,'step':0.05,'default':0.0})
 d['options'].append({'id':'visible_waves','name':'Visible physical water waves','description':'Optional stronger resolved nonperiodic open-water normals driving actual reflection, refraction, Fresnel and sun glint. Default 0 preserves baseline; recommended test 0.60. Close, covered, underwater, side and horizon paths are protected.','type':'float','min':0.0,'max':1.0,'step':0.05,'default':0.0})
 d['options'].append({'id':'far_surface_detail','name':'Middle-distance water ripples','description':'Optional footprint-limited intermediate-scale reflection normal and physically weighted Fresnel mix, only open top water at 28-110 blocks. Zero preserves R13. Recommended test 0.60; use broad distant reflection at 0.35. No geometry/refraction/shadow edits.','type':'float','min':0.0,'max':1.0,'step':0.05,'default':0.0})
 d['options'].append({'id':'far_water','name':'Distant water reflection detail','description':'Optional distance-filtered broad wave slopes and curved-shell cloud reflection optical length on distant open top water. Zero preserves original. Recommended 0.65. No changes to close water, underwater, shadows or refraction.','type':'float','min':0.0,'max':1.0,'step':0.05,'default':0.0})
 d['options'].append({'id':'contact_shadow_refine','name':'Contact shadow refinement','description':'Adaptive fine-terrain shadow footprint/bias and reuse of resolved screen/RT contact. No extra rays or AO pass. Zero original, recommended 0.60; inspect contact and acne in native test.','type':'float','min':0.0,'max':1.0,'step':0.05,'default':0.0})
 d['options'].append({'id':'foliage_diffuse','name':'Wrapped foliage lighting','description':'Optional material-ID leaf/plant diffuse wrap and restrained existing backlight transmission. Lighting normal only, no geometry/alpha/texture changes. Zero original, recommended 0.50.','type':'float','min':0.0,'max':1.0,'step':0.05,'default':0.0})
 d['options'].append({'id':'water_depth_refine','name':'Physical water thickness','description':'Optional actual depth behind water, refracted slab thickness and depth-coherent Beer-Lambert footprint sampling; solar-path caustic attenuation. Default 0 preserves baseline. Recommended independent test 0.70. Open top middle water only.','type':'float','min':0.0,'max':1.0,'step':0.05,'default':0.0})
 d['options'].append({'id':'water_ggx','name':'Physical water sun glint','description':'Optional GGX/Smith dielectric sun lobe with actual interface visibility, finite footprint roughness and unchanged radiance cap. Default 0 preserves baseline. Recommended independent test 0.55.','type':'float','min':0.0,'max':1.0,'step':0.05,'default':0.0})
 d['options'].append({'id':'cloud_light_fill','name':'Daylight cloud scattering fill','description':'Optional bounded cloud light diffusion using the existing optical path, High and above. Zero preserves baseline. Cloud shape, density, motion and shadows unchanged.','type':'float','min':0.0,'max':1.0,'step':0.05,'default':0.0})
 d['options'].append({'id':'distance_sky_scatter','name':'Distant spectral sky scattering','description':'Optional outdoor height-dependent aerial radiance using the real sky and solar angle, beyond 72 blocks only. Zero preserves baseline. No foreground, caves, liquids, storm or far-clip overlay.','type':'float','min':0.0,'max':1.0,'step':0.05,'default':0.0})
 d['options'].append({'id':'bloom_wide','name':'Wide emissive glow','description':'Optional broad smooth colored halo around visible tagged HDR emitters only. Recommended 0.65; zero preserves R15. No extra sky or daylight glow. Uses existing Bloom intensity.','type':'float','min':0.0,'max':1.0,'step':0.05,'default':0.0})
 d['options'].append({'id':'distant_softness','name':'Distant terrain anti-aliasing','description':'Optional adaptive 1-2 pixel, depth/normal-aware terrain softening beyond 72 blocks. Recommended 0.35; 0 leaves original lighting unchanged. No sky, water or foreground blur.','type':'float','min':0.0,'max':1.0,'step':0.05,'default':0.0})
 d['options'].append({'id':'grass_detail','name':'Cinematic grass contact lighting','description':'Optional grass geometry companion: close shadow map and actual ray-traced grass contact, only Cinematic. Off preserves original lighting.','type':'bool','default':False})
 d['options'].append({'id':'eye_adaptation','name':'Eye adaptation','description':'Temporal brightness metering from the actual view; 0 disables, gradual bright/dark transitions.','type':'float','min':0.0,'max':1.0,'step':0.05,'default':0.80,'resets':'view'})
 for page in d['pages']:
  if 'contact_shade' in page['items']:page['items'].insert(page['items'].index('contact_shade')+1,'contact_shadow_refine')
  if 'detail_strength' in page['items']:page['items'].insert(page['items'].index('detail_strength')+1,'distant_softness')
  if 'water_clarity' in page['items']:page['items'].insert(page['items'].index('water_clarity')+1,'far_water')
  if 'far_water' in page['items']:page['items'].insert(page['items'].index('far_water')+1,'far_surface_detail')
  if 'far_surface_detail' in page['items']:page['items'].insert(page['items'].index('far_surface_detail')+1,'visible_waves')
  if 'visible_waves' in page['items']:page['items'][page['items'].index('visible_waves')+1:page['items'].index('visible_waves')+1]=['water_depth_refine','water_ggx']
  if 'bloom' in page['items']:page['items'].insert(page['items'].index('bloom')+1,'bloom_wide')
  if 'exposure' in page['items']:page['items'].insert(page['items'].index('exposure')+1,'eye_adaptation')
  if page['id']=='lighting':page['items']+=['material_detail','grass_detail','distant_light_balance','natural_light','vegetation_softness','foliage_diffuse']
  if page['id']=='atmosphere':page['items']+=['volume_reach','natural_sky_light','distance_atmosphere','cloud_light_fill','distance_sky_scatter']
 if rt:
  next(x for x in d['pages'] if x['id']=='lighting')['items']+=['bounce_strength']
 else:
  d['options']=[o for o in d['options'] if o['id']!='bounce_strength']
 d['pages'][0]['name']='Ultra Weather';d['pages'][0]['items'].insert(1,'page:weather_fronts')
 d['pages'].append({'id':'weather_fronts','name':'Dynamic Weather','items':['precipitation_amount','snow_softness','rain_wetness','rain_detail','cloud_amount','page:rain_ground','page:weather_air','page:weather_wind']})
 d['pages'] += [{'id':'rain_ground','name':'Rain, puddles & ripples','items':['puddle_amount','puddle_reflections','ripple_amount']},{'id':'weather_air','name':'Local fog & dry dust','items':['fog_amount','fog_ceiling','sand_amount','sand_streams']},{'id':'weather_wind','name':'Wind & fronts','items':['wind_amount','front_speed','rain_variation']}]
 if rt:
  d['options'].append({'id':'rt_mode','name':'Hardware ray queries','description':'Auto device capability; off uses raster, reflections trace water/puddles, full adds near ray shadows and contact AO. No effect if unsupported. Restart after switching packs.','type':'choice','values':['Off','Reflections','Full'],'default':'Full'})
  d['pages'][0]['items'].insert(1,'rt_mode')
 keys={o['id'] for o in d['options']};assert len(keys)==len(d['options'])<=128
 used={x for page in d['pages'] for x in page['items'] if x and not x.startswith('page:')};assert used==keys,(keys-used,used-keys)
 pageids={x['id'] for x in d['pages']};reachable={'main'}
 while True:
  nextids=reachable|{x[5:] for page in d['pages'] if page['id'] in reachable for x in page['items'] if x.startswith('page:')}
  if nextids==reachable:break
  reachable=nextids
 assert reachable==pageids
 files={'LICENSE','README.md',*d['shared']}
 stages=[d['sky'],d['material'],d['vertex'],d['weather'],*d['post']]
 for stage in stages+list(d['textures']):files.add(stage['file']);files.update(stage.get('files',[]))
 wgsl=[f for f in files if f.endswith('.wgsl')];override=set(re.findall(r'\boverride\s+(\w+)\s*:', '\n'.join((src/f).read_text('utf8') for f in wgsl)))
 engine_only={d['shadow']['resolution_option'],d['shadow']['distance_option']};assert override==keys-engine_only,(override-keys,keys-override-engine_only)
 # Validate stage-local top-level declarations; material + vertex share one module.
 for stage in [d['sky'],d['weather'],*d['post'],d['material']]:
  more=[d['vertex']['file']] if stage is d['material'] else []
  names=d['shared']+stage.get('files',[])+[stage['file']]+more
  declarations={}
  for f in names:
   raw=re.sub(r'//[^\n]*','',(src/f).read_text('utf8'))
   assert raw.count('{')==raw.count('}'),f
   for k in re.findall(r'(?m)^\s*(?:fn|struct|override|const)\s+(\w+)\b',raw):
    # Shared compatible override declarations in original Polaris appear in different modules only.
    assert k not in declarations,(stage['file'],k,f,declarations.get(k));declarations[k]=f
 text=manifest(d);assert tomllib.loads(text)==d
 (root/('manifest-rt.toml' if rt else 'manifest-raster.toml')).write_text(text,encoding='utf8')
 out=root/('Horizon-Ultra-Weather-RT.hshader' if rt else 'Horizon-Ultra-Weather.hshader')
 entries={f:(src/f).read_bytes() for f in files};entries['horizon-shaders.toml']=text.encode('utf8');assert sum(map(len,entries.values()))<8*1024**2
 with zipfile.ZipFile(out,'w') as z:
  for name,data in sorted(entries.items()):
   if name.endswith('.png'):assert len(data)<=1024**2
   if name.endswith('.wgsl'):assert len(data)<=262144
   z.writestr(zipfile.ZipInfo(name,(2026,12,23,0,0,0)),data,compress_type=zipfile.ZIP_DEFLATED,compresslevel=6)
 with zipfile.ZipFile(out) as z:assert z.testzip() is None and set(z.namelist())==set(entries) and all(z.read(f)==b for f,b in entries.items())
 print(out.name,len(entries),len(keys),out.stat().st_size,hashlib.sha256(out.read_bytes()).hexdigest())
if __name__=='__main__':build(False);build(True)

