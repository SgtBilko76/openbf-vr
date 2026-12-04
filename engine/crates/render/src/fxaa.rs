//! FXAA (Fast Approximate Anti-Aliasing) as a single full-screen post pass.
//! It runs over a finished eye image (scene + reticle + visor) and smooths
//! luminance edges — the well-tested three.js / NVIDIA FXAA 3.11 quality
//! variant. The pass reads `source` and writes a fully-overwritten `target`,
//! so it can be inserted between the last scene pass and the blit.
use crate::{bindings, FrameTarget};

pub struct FxaaPass {
    layout: wgpu::BindGroupLayout,
    pipeline: wgpu::RenderPipeline,
    sampler: wgpu::Sampler,
    display: wgpu::TextureFormat,
}

impl FxaaPass {
    pub fn new(device: &wgpu::Device, format: wgpu::TextureFormat) -> Self {
        let layout = device.create_bind_group_layout(&wgpu::BindGroupLayoutDescriptor {
            label: Some("fxaa bindings"),
            entries: &[
                bindings::texture_layout(0, true),
                bindings::sampler_layout(1),
            ],
        });
        let pipeline_layout = device.create_pipeline_layout(&wgpu::PipelineLayoutDescriptor {
            label: Some("fxaa pipeline layout"),
            bind_group_layouts: &[&layout],
            push_constant_ranges: &[],
        });
        let shader = crate::made::shader_module(
            device,
            wgpu::ShaderModuleDescriptor {
                label: Some("fxaa shader"),
                source: wgpu::ShaderSource::Wgsl(include_str!("fxaa.wgsl").into()),
            },
        );
        // FXAA blends display values, so operate in the non-sRGB space.
        let display = format.remove_srgb_suffix();
        let pipeline = crate::pipelines::PipelineDesc {
            label: "fxaa",
            layout: &pipeline_layout,
            vs: "vs_fxaa",
            buffers: &[],
            fs: "fs_fxaa",
            blend: None,
            depth_write: false,
            depth_compare: None,
        }
        .build(device, &shader, display);
        let sampler = device.create_sampler(&wgpu::SamplerDescriptor {
            label: Some("fxaa linear"),
            mag_filter: wgpu::FilterMode::Linear,
            min_filter: wgpu::FilterMode::Linear,
            ..Default::default()
        });
        Self {
            layout,
            pipeline,
            sampler,
            display,
        }
    }

    /// Render `source` (the finished eye image) through FXAA into `target`.
    pub fn draw(
        &self,
        renderer: &crate::Renderer,
        encoder: &mut wgpu::CommandEncoder,
        target: &FrameTarget,
        source: &FrameTarget,
    ) {
        let device = renderer.device();
        let display_view = |frame: &FrameTarget| {
            frame
                .view()
                .texture()
                .create_view(&wgpu::TextureViewDescriptor {
                    format: Some(self.display),
                    ..Default::default()
                })
        };
        let source = display_view(source);
        let target = display_view(target);
        let group = device.create_bind_group(&wgpu::BindGroupDescriptor {
            label: Some("fxaa input"),
            layout: &self.layout,
            entries: &[
                bindings::texture_view(0, &source),
                wgpu::BindGroupEntry {
                    binding: 1,
                    resource: wgpu::BindingResource::Sampler(&self.sampler),
                },
            ],
        });
        let mut pass = encoder.begin_render_pass(&wgpu::RenderPassDescriptor {
            label: Some("fxaa"),
            color_attachments: &[Some(wgpu::RenderPassColorAttachment {
                view: &target,
                resolve_target: None,
                depth_slice: None,
                ops: wgpu::Operations {
                    load: wgpu::LoadOp::Clear(wgpu::Color::BLACK),
                    store: wgpu::StoreOp::Store,
                },
            })],
            ..Default::default()
        });
        pass.set_pipeline(&self.pipeline);
        pass.set_bind_group(0, &group, &[]);
        pass.draw(0..3, 0..1);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    #[ignore = "requires a GPU adapter"]
    fn the_pass_builds_and_keeps_a_flat_frame() {
        let renderer = crate::Renderer::new_headless(64, 64).unwrap();
        let [source, target] = [(); 2].map(|()| renderer.frame_target([64, 64]).unwrap());
        // Building the pass validates the WGSL against the pipeline layout.
        let pass = FxaaPass::new(renderer.device(), renderer.surface_format());
        // Fill the source with a known colour (a flat, edge-free frame).
        {
            let mut encoder = renderer.device().create_command_encoder(&Default::default());
            encoder.begin_render_pass(&wgpu::RenderPassDescriptor {
                color_attachments: &[Some(wgpu::RenderPassColorAttachment {
                    view: source.view(),
                    resolve_target: None,
                    depth_slice: None,
                    ops: wgpu::Operations {
                        load: wgpu::LoadOp::Clear(wgpu::Color::RED),
                        store: wgpu::StoreOp::Store,
                    },
                })],
                ..Default::default()
            });
            renderer.queue().submit([encoder.finish()]);
        }
        // Run FXAA over it.
        {
            let mut encoder = renderer.device().create_command_encoder(&Default::default());
            pass.draw(&renderer, &mut encoder, &target, &source);
            renderer.queue().submit([encoder.finish()]);
        }
        // Read back the centre pixel: a flat red frame must survive as red.
        let buffer = crate::resources::buffer(
            renderer.device(),
            "fxaa readback",
            256,
            wgpu::BufferUsages::COPY_DST | wgpu::BufferUsages::MAP_READ,
        );
        let mut encoder = renderer.device().create_command_encoder(&Default::default());
        encoder.copy_texture_to_buffer(
            wgpu::TexelCopyTextureInfo {
                texture: target.view().texture(),
                mip_level: 0,
                origin: wgpu::Origin3d { x: 32, y: 32, z: 0 },
                aspect: wgpu::TextureAspect::All,
            },
            wgpu::TexelCopyBufferInfo {
                buffer: &buffer,
                layout: wgpu::TexelCopyBufferLayout {
                    offset: 0,
                    bytes_per_row: Some(256),
                    rows_per_image: None,
                },
            },
            wgpu::Extent3d { width: 1, height: 1, depth_or_array_layers: 1 },
        );
        renderer.queue().submit([encoder.finish()]);
        let slice = buffer.slice(..);
        let (tx, rx) = std::sync::mpsc::channel();
        slice.map_async(wgpu::MapMode::Read, move |r| {
            let _ = tx.send(r);
        });
        renderer.device().poll(wgpu::PollType::wait_indefinitely()).unwrap();
        rx.recv().unwrap().unwrap();
        let data = slice.get_mapped_range();
        let r = data[0] as f32 / 255.0;
        let g = data[1] as f32 / 255.0;
        let b = data[2] as f32 / 255.0;
        drop(data);
        buffer.unmap();
        assert!(r > 0.9, "centre r = {r}, expected ~1.0");
        assert!(g < 0.2, "centre g = {g}, expected ~0.0");
        assert!(b < 0.2, "centre b = {b}, expected ~0.0");
    }
}
