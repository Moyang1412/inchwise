use super::comments::{ordered_comments, WorkComment};
use super::{AiError, DeepSeekClient};
use chrono::{DateTime, Utc};
use regex::Regex;
use serde::{Deserialize, Serialize};
use std::sync::OnceLock;

pub const MAX_AI_COMMENT_LINES: usize = 80;
pub const MAX_AI_COMMENT_CHARS: usize = 8_000;

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AiCommentInsight {
    pub praise_points: Vec<String>,
    pub pain_points: Vec<String>,
    pub topic_ideas: Vec<String>,
    pub next_improvement: String,
    pub analyzed_comment_count: usize,
    pub generated_at: String,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct RawInsight {
    praise_points: Option<Vec<String>>,
    pain_points: Option<Vec<String>>,
    topic_ideas: Option<Vec<String>>,
    next_improvement: Option<String>,
}

fn collapse_whitespace_lines(raw: &str) -> String {
    raw.split(['\r', '\n'])
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .collect::<Vec<_>>()
        .join(" ")
        .trim()
        .to_string()
}

fn truncate_chars(text: &str, max_chars: usize) -> String {
    text.chars().take(max_chars).collect()
}

/// Builds anonymized comment lines ordered by `(likes DESC, time DESC)`.
/// Strictly strips `author`, `ip`, `id`, and `time`.
pub fn sanitized_comment_payload(
    comments: &[WorkComment],
    max_comments: usize,
    max_characters: usize,
) -> (Vec<String>, usize) {
    let ordered = ordered_comments(comments);
    let mut lines: Vec<String> = Vec::new();
    let mut total_chars: usize = 0;
    let mut count: usize = 0;

    let mut append_line = |line: String| -> bool {
        if count >= max_comments {
            return false;
        }
        let line_chars = line.chars().count();
        let sep = if lines.is_empty() { 0 } else { 1 };
        let next_chars = total_chars + line_chars + sep;
        if next_chars > max_characters {
            return false;
        }
        lines.push(line);
        total_chars = next_chars;
        count += 1;
        true
    };

    for comment in &ordered {
        let clean = collapse_whitespace_lines(&comment.text);
        if clean.is_empty() {
            continue;
        }
        let likes_part = if comment.likes.unwrap_or(0) > 0 {
            format!("赞 {}", comment.likes.unwrap_or(0))
        } else {
            "评论".to_string()
        };
        let top_line = format!("[{likes_part}] {}", truncate_chars(&clean, 240));
        if !append_line(top_line) {
            break;
        }
        if let Some(replies) = &comment.replies {
            for reply in replies.iter().take(3) {
                let clean_reply = collapse_whitespace_lines(&reply.text);
                if clean_reply.is_empty() {
                    continue;
                }
                let reply_line = format!("  - [回复] {}", truncate_chars(&clean_reply, 160));
                if !append_line(reply_line) {
                    break;
                }
            }
        }
    }

    (lines, count)
}

pub async fn summarize_work_comments_ai(
    client: &DeepSeekClient,
    title: &str,
    platform: &str,
    comments: &[WorkComment],
    now: DateTime<Utc>,
) -> Result<AiCommentInsight, AiError> {
    let (lines, count) =
        sanitized_comment_payload(comments, MAX_AI_COMMENT_LINES, MAX_AI_COMMENT_CHARS);
    if count == 0 {
        return Err(AiError::InvalidInput("暂无可分析的评论文本。".into()));
    }

    let system = "你是短视频评论区分析助手。请仅基于提供的匿名评论内容做事实性归纳，不编造评论里没有的信息，不输出任何用户昵称或 IP。\n\
请严格返回单个 JSON 对象（不要使用多余解释），格式如下：\n\
{\"praisePoints\":[\"...\"],\"painPoints\":[\"...\"],\"topicIdeas\":[\"...\"],\"nextImprovement\":\"...\"}\n\
要求：\n\
- praisePoints：1~3 条观众认可/夸赞的点；没有则返回空数组 []\n\
- painPoints：1~3 条观众吐槽、质疑或没看懂的点；没有则返回空数组 []\n\
- topicIdeas：1~3 条从高频追问提炼的下期选题建议；没有则返回空数组 []\n\
- nextImprovement：1 句具体可执行的「下次怎么改」建议（不超过 120 字）";

    let user = format!(
        "作品标题：{}\n平台：{}\n评论样本（共 {} 条，已脱敏）：\n{}",
        title.trim(),
        platform.trim(),
        count,
        lines.join("\n")
    );

    let raw = client.generate_script(system, &user).await?;
    parse_ai_comment_insight_response(&raw, count, now)
}

pub fn parse_ai_comment_insight_response(
    raw: &str,
    analyzed_count: usize,
    now: DateTime<Utc>,
) -> Result<AiCommentInsight, AiError> {
    static FENCE_RE: OnceLock<Regex> = OnceLock::new();
    let fence_re = FENCE_RE.get_or_init(|| {
        Regex::new(r"```[a-zA-Z0-9_-]*[ \t]*(?:\r?\n)?([\s\S]*?)```").expect("valid fence regex")
    });

    for cap in fence_re.captures_iter(raw) {
        if let Some(body) = cap.get(1) {
            if let Some(insight) = decode_first_valid(body.as_str(), analyzed_count, now) {
                return Ok(insight);
            }
        }
    }

    if let Some(insight) = decode_first_valid(raw, analyzed_count, now) {
        return Ok(insight);
    }

    Err(AiError::MalformedResponse(
        "AI 评论洞察返回内容不是有效结构化 JSON。".into(),
    ))
}

fn decode_first_valid(
    text: &str,
    analyzed_count: usize,
    now: DateTime<Utc>,
) -> Option<AiCommentInsight> {
    let trimmed = text.trim();
    if let Ok(decoded) = serde_json::from_str::<RawInsight>(trimmed) {
        if let Some(insight) = build_insight(decoded, analyzed_count, now) {
            return Some(insight);
        }
    }

    for (idx, ch) in trimmed.char_indices() {
        if ch == '{' {
            if let Some(candidate) = extract_balanced_object(&trimmed[idx..]) {
                if let Ok(decoded) = serde_json::from_str::<RawInsight>(candidate) {
                    if let Some(insight) = build_insight(decoded, analyzed_count, now) {
                        return Some(insight);
                    }
                }
            }
        }
    }

    None
}

fn extract_balanced_object(slice: &str) -> Option<&str> {
    let mut depth: usize = 0;
    let mut in_string = false;
    let mut escaped = false;

    for (idx, ch) in slice.char_indices() {
        if in_string {
            if escaped {
                escaped = false;
            } else if ch == '\\' {
                escaped = true;
            } else if ch == '"' {
                in_string = false;
            }
        } else {
            match ch {
                '"' => in_string = true,
                '{' => depth += 1,
                '}' => {
                    depth = depth.saturating_sub(1);
                    if depth == 0 {
                        return Some(&slice[..idx + ch.len_utf8()]);
                    }
                }
                _ => {}
            }
        }
    }

    None
}

fn build_insight(
    raw: RawInsight,
    analyzed_count: usize,
    now: DateTime<Utc>,
) -> Option<AiCommentInsight> {
    let clean_list = |items: Option<Vec<String>>| -> Vec<String> {
        items
            .unwrap_or_default()
            .into_iter()
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty())
            .collect()
    };

    let praise_points = clean_list(raw.praise_points);
    let pain_points = clean_list(raw.pain_points);
    let topic_ideas = clean_list(raw.topic_ideas);
    let next_improvement = raw.next_improvement.unwrap_or_default().trim().to_string();

    if praise_points.is_empty()
        && pain_points.is_empty()
        && topic_ideas.is_empty()
        && next_improvement.is_empty()
    {
        return None;
    }

    Some(AiCommentInsight {
        praise_points,
        pain_points,
        topic_ideas,
        next_improvement,
        analyzed_comment_count: analyzed_count,
        generated_at: now.format("%Y-%m-%dT%H:%M:%SZ").to_string(),
    })
}
