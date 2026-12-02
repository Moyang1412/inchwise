use super::{AiError, DeepSeekClient};
use crate::state::BenchmarkVideo;

pub const MAX_BENCHMARK_TRANSCRIPT_CHARS: usize = 12_000;

pub fn build_benchmark_study_prompts(video: &BenchmarkVideo) -> Result<(String, String), AiError> {
    if video.transcript.trim().is_empty()
        && video.summary_text.trim().is_empty()
        && video.title.trim().is_empty()
    {
        return Err(AiError::InvalidInput(
            "请先补充标题、简介或逐字稿，再开始结构拆解。".into(),
        ));
    }

    let transcript = if video.transcript.chars().count() > MAX_BENCHMARK_TRANSCRIPT_CHARS {
        let prefix: String = video
            .transcript
            .chars()
            .take(MAX_BENCHMARK_TRANSCRIPT_CHARS)
            .collect();
        format!("{prefix}\n[逐字稿已截断，以上为前 12000 字]")
    } else {
        video.transcript.clone()
    };

    let system = "你是短视频内容分析师。请基于给定素材做事实清楚、可执行的中文拉片拆解，不虚构素材中没有的信息。请严格按五个模块输出，并为每个模块写出观察依据。若逐字稿包含时间码，请在模块 1 至 4 的标题或首行标注对应的时间区间（例如 [00:00-00:05]），模块 5 仅列动作清单无需标注时间区间。".to_string();
    let user = format!(
        "请拆解这条对标视频。\n\
标题：{}\n\
作者：{}\n\
简介：{}\n\
逐字稿：\n\
{}\n\n\
请按以下五个模块输出（若素材含时间码，模块 1–4 请附可选 [mm:ss-mm:ss] 锚点）：\n\
1. 前 3 秒钩子与留人机制\n\
2. 内容结构与节奏脉络\n\
3. 情绪转折与表达亮点\n\
4. 互动引导与转化设计\n\
5. 可迁移借鉴清单（3 条具体可执行动作）",
        video.title, video.author, video.summary_text, transcript
    );

    Ok((system, user))
}

pub async fn analyze_benchmark_structure(
    client: &DeepSeekClient,
    video: &BenchmarkVideo,
) -> Result<String, AiError> {
    let (system, user) = build_benchmark_study_prompts(video)?;
    client.generate_script(&system, &user).await
}
