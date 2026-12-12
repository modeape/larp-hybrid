use super::*;
use crate::native::{ComputeIo, ResourceType, RootParam, StageIo, UsedResource};
const S_ENDPGM: u32 = 0xBF81_0000;

fn native_of(body: &[u32], wave64: bool, threads: u32) -> NativeProgram {
    let mut words = vec![
        0xBE85_0380, // s_mov_b32 s5, 0
        0x3D << 26 | 0x02 << 18 | 8 << 6 | 2,
        125 << 25, // s_load_dwordx4 s[8:11], s[4:5], 0
    ];
    words.extend_from_slice(body);
    words.push(S_ENDPGM);
    NativeProgram {
        stage: HwStage::Cs,
        wave64,
        vgprs: 16,
        layout: vec![
            RootParam {
                root: RootType::Constants,
                table_offset_dwords: 0,
                sgprs: 4,
                base_register: 0,
                user_data: 0,
                slot: 0,
            },
            RootParam {
                root: RootType::Table,
                table_offset_dwords: 0,
                sgprs: 1,
                base_register: 0,
                user_data: 4,
                slot: 1,
            },
        ],
        used: vec![UsedResource {
            kind: ResourceType::Uav,
            root: RootType::Table,
            table_offset_dwords: 0,
            lower_bound: 0,
            stride: 0,
            dwords: 4,
            user_data: 4,
            slot: 1,
        }],
        io: StageIo::Cs(ComputeIo {
            rsrc2: 5 << 1, // 5 user SGPRs: s0..s4
            threads: [threads, 1, 1],
        }),
        code: words.iter().flat_map(|w| w.to_le_bytes()).collect(),
    }
}

#[test]
fn partial_wave_sizes_validate_without_changing_group_dimensions() {
    let bytes = container::build(&[]);
    let container = Container::parse(&bytes).unwrap();
    let previous = lower::TEST_HOST_WAVE.replace(Some(32));
    for threads in [33, 36, 48, 64] {
        let native = native_of(
            &[
                0xD765_0002,
                0x0001_00C1,
                0xD766_0002,
                0x0002_04C1,
                0x3402_0082,
                0xE070_1000,
                0x8002_0201,
            ],
            true,
            threads,
        );
        let program = ir::build(&native.code, true, native.vgprs).unwrap();
        let st = structure::structure(&program).unwrap();
        let io = io::raise(&program, &native).unwrap();
        let res = resource::track(&program, &native.layout, native.stage, Some(&st)).unwrap();
        let (mut shader, width) =
            emit_program(&container, &native, &program, &st, &io, &res).unwrap();
        assert_eq!(width, Some(32));
        let psv = Container::parse(&shader.dxil)
            .unwrap()
            .part(FourCC::PSV0)
            .unwrap()
            .data;
        assert_eq!(u32::from_le_bytes(psv[40..44].try_into().unwrap()), threads);
        if let Ok(mut validator) =
            validator::Validator::load(validator::Validator::default_path().as_deref())
        {
            validator.validate(&mut shader.dxil).unwrap();
        }
    }
    lower::TEST_HOST_WAVE.set(previous);
}
#[test]
#[ignore = "requires a hardware GPU supporting 32-lane waves and the DXIL validator"]
fn partial_wave_covers_a_6_by_6_group_without_writing_past_it() {
    let _serial = super::host::GPU_TEST_LOCK
        .lock()
        .unwrap_or_else(|error| error.into_inner());
    let mut native = native_of(
        &[
            0xD765_0002,
            0x0001_00C1,
            0xD766_0002,
            0x0002_04C1,
            0xD569_0003,
            0x0002_0200,
            0x4A06_0700,
            0x3408_0682,
            0x4A04_0481,
            0xE070_1000,
            0x8002_0204,
        ],
        true,
        36,
    );
    native.io = StageIo::Cs(ComputeIo {
        rsrc2: (5 << 1) | (1 << 11),
        threads: [6, 6, 1],
    });
    let bytes = container::build(&[]);
    let container = Container::parse(&bytes).unwrap();
    let program = ir::build(&native.code, true, native.vgprs).unwrap();
    let previous = lower::TEST_HOST_WAVE.replace(Some(32));
    let result = translate_built(&container, &native, &program);
    lower::TEST_HOST_WAVE.set(previous);
    let mut shader = result.unwrap();
    let mut validator =
        validator::Validator::load(validator::Validator::default_path().as_deref()).unwrap();
    validator.validate(&mut shader.dxil).unwrap();
    let hosts = super::buffer_tests::gpu::wave_hosts(32);
    assert!(!hosts.is_empty(), "requires a wave32 adapter");
    for (adapter, host) in hosts {
        let words = super::buffer_tests::gpu::run_words(&host, &shader, [6, 0, 0, 0], 64).unwrap();
        assert_eq!(&words[..36], (1..=36).collect::<Vec<_>>(), "{adapter}");
        assert_eq!(&words[36..], &[0; 28], "{adapter}");
        eprintln!("{adapter}: all 36 values and 28 padding words matched");
    }
}
