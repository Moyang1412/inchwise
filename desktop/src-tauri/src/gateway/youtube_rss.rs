use super::cdn::normalize_remote_media_url;
use super::parser::work_date;
use super::{GatewayError, GatewaySource, GatewayWork};
use chrono::{DateTime, Utc};
use quick_xml::events::Event;
use quick_xml::Reader;
use regex::Regex;
use reqwest::redirect::Policy;
use std::collections::HashMap;
use std::sync::OnceLock;
use std::time::Duration;
use url::Url;

pub const YOUTUBE_RSS_TIMEOUT: Duration = Duration::from_secs(12);
pub const YOUTUBE_RSS_MAX_BYTES: usize = 2 * 1024 * 1024;
pub const YOUTUBE_RSS_MAX_ENTRIES: usize = 15;
pub const YOUTUBE_RSS_BASE_URL: &str = "https://www.youtube.com/feeds/videos.xml";

pub fn is_youtube_channel_id(value: &str) -> bool {
    static RE: OnceLock<Regex> = OnceLock::new();
    let re = RE.get_or_init(|| Regex::new(r"^UC[A-Za-z0-9_-]{10,64}$").unwrap());
    re.is_match(value.trim())
}

pub struct YouTubeRss;

impl YouTubeRss {
    /// Best-effort fetch of YouTube's official zero-quota Atom RSS feed. Returns an empty vector on
    /// network or parse errors so caller refreshes still succeed with TikHub/Monid results.
    pub async fn fetch_works(channel_id: &str) -> Vec<GatewayWork> {
        Self::fetch_works_from_base(YOUTUBE_RSS_BASE_URL, channel_id)
            .await
            .unwrap_or_default()
    }

    pub async fn fetch_works_from_base(
        base_url: &str,
        channel_id: &str,
    ) -> Result<Vec<GatewayWork>, GatewayError> {
        let trimmed = channel_id.trim();
        if !is_youtube_channel_id(trimmed) {
            return Err(GatewayError::InvalidInput {
                detail: "invalid YouTube channel_id (expected ^UC[A-Za-z0-9_-]{10,64}$)"
                    .to_string(),
            });
        }
        let mut url = Url::parse(base_url).map_err(|err| GatewayError::InvalidInput {
            detail: format!("invalid RSS base URL: {err}"),
        })?;
        url.query_pairs_mut().append_pair("channel_id", trimmed);

        let client = reqwest::Client::builder()
            .redirect(Policy::none())
            .timeout(YOUTUBE_RSS_TIMEOUT)
            .build()
            .map_err(|err| GatewayError::Network {
                gateway: GatewaySource::TikHub,
                detail: err.to_string(),
            })?;

        let mut resp = client
            .get(url)
            .header(
                reqwest::header::ACCEPT,
                "application/atom+xml, application/xml, text/xml;q=0.9",
            )
            .send()
            .await
            .map_err(|err| GatewayError::Network {
                gateway: GatewaySource::TikHub,
                detail: err.to_string(),
            })?;

        if !resp.status().is_success() {
            return Err(GatewayError::HttpStatus {
                gateway: GatewaySource::TikHub,
                status: resp.status().as_u16(),
                detail: "YouTube RSS returned non-success status".to_string(),
            });
        }

        if let Some(len) = resp.content_length() {
            if len > YOUTUBE_RSS_MAX_BYTES as u64 {
                return Err(GatewayError::InvalidInput {
                    detail: format!("RSS_OVERSIZE:{len}"),
                });
            }
        }

        let mut buf = Vec::new();
        while let Some(chunk) = resp.chunk().await.map_err(|err| GatewayError::Network {
            gateway: GatewaySource::TikHub,
            detail: err.to_string(),
        })? {
            if buf.len().saturating_add(chunk.len()) > YOUTUBE_RSS_MAX_BYTES {
                return Err(GatewayError::InvalidInput {
                    detail: format!("RSS_OVERSIZE:>{YOUTUBE_RSS_MAX_BYTES}"),
                });
            }
            buf.extend_from_slice(&chunk);
        }

        if buf.is_empty() {
            return Ok(Vec::new());
        }

        parse_youtube_rss_works(&buf)
    }
}

pub fn parse_youtube_rss_works(bytes: &[u8]) -> Result<Vec<GatewayWork>, GatewayError> {
    if bytes.len() > YOUTUBE_RSS_MAX_BYTES {
        return Err(GatewayError::InvalidInput {
            detail: format!("RSS_OVERSIZE:{}", bytes.len()),
        });
    }
    if bytes.is_empty() {
        return Ok(Vec::new());
    }

    let xml = std::str::from_utf8(bytes).map_err(|err| GatewayError::MalformedResponse {
        gateway: GatewaySource::TikHub,
        detail: format!("YouTube RSS is not valid UTF-8: {err}"),
    })?;

    static XXE_RE: OnceLock<Regex> = OnceLock::new();
    let xxe_re = XXE_RE.get_or_init(|| Regex::new(r"(?i)<!\s*(?:DOCTYPE|ENTITY)\b").unwrap());
    if xxe_re.is_match(xml) {
        return Err(GatewayError::InvalidInput {
            detail: "XML_EXTERNAL_ENTITY_BLOCKED: DOCTYPE/ENTITY declarations are rejected"
                .to_string(),
        });
    }

    let mut reader = Reader::from_str(xml);
    reader.config_mut().trim_text(false);

    let mut works = Vec::new();
    let mut in_entry = false;
    let mut current_element = String::new();
    let mut text_buffer = String::new();

    let mut video_id = String::new();
    let mut title = String::new();
    let mut media_title = String::new();
    let mut link_url: Option<String> = None;
    let mut published_text = String::new();
    let mut cover_url: Option<String> = None;
    let mut views: Option<i64> = None;
    let mut likes: Option<i64> = None;

    let now = Utc::now();

    loop {
        match reader.read_event() {
            Ok(Event::DocType(_)) => {
                return Err(GatewayError::InvalidInput {
                    detail: "XML_EXTERNAL_ENTITY_BLOCKED: DOCTYPE declaration rejected".to_string(),
                });
            }
            Ok(Event::Start(ref e)) => {
                let name = e.name().as_ref().to_ascii_lowercase();
                if name == "entry" {
                    in_entry = true;
                    current_element.clear();
                    text_buffer.clear();
                    video_id.clear();
                    title.clear();
                    media_title.clear();
                    link_url = None;
                    published_text.clear();
                    cover_url = None;
                    views = None;
                    likes = None;
                } else if in_entry {
                    current_element = name.clone();
                    text_buffer.clear();
                    handle_entry_attributes(
                        &name,
                        e,
                        &mut link_url,
                        &mut cover_url,
                        &mut views,
                        &mut likes,
                    );
                }
            }
            Ok(Event::Empty(ref e)) => {
                if in_entry {
                    let name = e.name().as_ref().to_ascii_lowercase();
                    handle_entry_attributes(
                        &name,
                        e,
                        &mut link_url,
                        &mut cover_url,
                        &mut views,
                        &mut likes,
                    );
                }
            }
            Ok(Event::Text(ref e)) => {
                if in_entry && !current_element.is_empty() {
                    let raw_text: &str = e.as_ref();
                    if let Ok(unescaped) = quick_xml::escape::unescape(raw_text) {
                        text_buffer.push_str(&unescaped);
                    } else {
                        text_buffer.push_str(raw_text);
                    }
                }
            }
            Ok(Event::CData(ref e)) => {
                if in_entry && !current_element.is_empty() {
                    text_buffer.push_str(e.as_ref());
                }
            }
            Ok(Event::GeneralRef(ref e)) => {
                if in_entry && !current_element.is_empty() {
                    let raw_ref: &str = e.as_ref();
                    let entity = format!("&{raw_ref};");
                    if let Ok(unescaped) = quick_xml::escape::unescape(&entity) {
                        text_buffer.push_str(&unescaped);
                    } else {
                        return Err(GatewayError::InvalidInput {
                            detail: format!("XML_EXTERNAL_ENTITY_BLOCKED: unknown entity {entity}"),
                        });
                    }
                }
            }
            Ok(Event::End(ref e)) => {
                let name = e.name().as_ref().to_ascii_lowercase();
                if name == "entry" {
                    in_entry = false;
                    let trimmed_id = video_id.trim().to_string();
                    let resolved_title = if title.trim().is_empty() {
                        media_title.trim().to_string()
                    } else {
                        title.trim().to_string()
                    };
                    if !trimmed_id.is_empty() && !resolved_title.is_empty() {
                        let published_at = work_date(
                            Some(&serde_json::Value::String(published_text.clone())),
                            false,
                            now,
                        );
                        works.push(GatewayWork {
                            id: trimmed_id,
                            title: resolved_title,
                            url: link_url.take(),
                            published_at,
                            views,
                            likes,
                            comments: None,
                            shares: None,
                            collects: None,
                            cover_url: cover_url.take(),
                        });
                        if works.len() >= YOUTUBE_RSS_MAX_ENTRIES {
                            break;
                        }
                    }
                } else if in_entry {
                    let value = text_buffer.trim();
                    match name.as_str() {
                        "yt:videoid" | "videoid" => {
                            if !value.is_empty() {
                                video_id = value.to_string();
                            }
                        }
                        "title" => {
                            if title.is_empty() && !value.is_empty() {
                                title = value.to_string();
                            }
                        }
                        "media:title" => {
                            if media_title.is_empty() && !value.is_empty() {
                                media_title = value.to_string();
                            }
                        }
                        "published" if published_text.is_empty() && !value.is_empty() => {
                            published_text = value.to_string();
                        }
                        _ => {}
                    }
                    current_element.clear();
                    text_buffer.clear();
                }
            }
            Ok(Event::Eof) => break,
            Err(err) => {
                return Err(GatewayError::MalformedResponse {
                    gateway: GatewaySource::TikHub,
                    detail: format!("YouTube RSS XML parse error: {err}"),
                });
            }
            _ => {}
        }
    }

    Ok(works)
}

fn handle_entry_attributes(
    element_name: &str,
    tag: &quick_xml::events::BytesStart<'_>,
    link_url: &mut Option<String>,
    cover_url: &mut Option<String>,
    views: &mut Option<i64>,
    likes: &mut Option<i64>,
) {
    let mut attrs = HashMap::<String, String>::new();
    for attr in tag.attributes().flatten() {
        let key = attr.key.as_ref().to_ascii_lowercase();
        let val = attr
            .normalized_value(quick_xml::XmlVersion::Implicit1_0)
            .map(|c| c.into_owned())
            .unwrap_or_else(|_| attr.value.as_ref().to_string());
        attrs.insert(key, val);
    }

    if element_name == "link" {
        let rel = attrs
            .get("rel")
            .map(String::as_str)
            .unwrap_or("alternate")
            .to_ascii_lowercase();
        if rel == "alternate" {
            if let Some(href) = attrs
                .get("href")
                .map(|s| s.trim())
                .filter(|s| !s.is_empty())
            {
                if let Some(parsed) = validate_youtube_link(href) {
                    *link_url = Some(parsed.to_string());
                }
            }
        }
    } else if element_name == "media:thumbnail" || element_name == "thumbnail" {
        if cover_url.is_none() {
            if let Some(raw) = attrs.get("url").map(|s| s.trim()) {
                if let Some(u) = normalize_remote_media_url(raw) {
                    *cover_url = Some(u.to_string());
                }
            }
        }
    } else if element_name == "media:statistics" || element_name == "statistics" {
        if let Some(parsed) = attrs
            .get("views")
            .and_then(|s| s.trim().parse::<i64>().ok())
        {
            if parsed >= 0 {
                *views = Some(parsed);
            }
        }
    } else if element_name == "media:starrating" || element_name == "starrating" {
        if let Some(parsed) = attrs
            .get("count")
            .and_then(|s| s.trim().parse::<i64>().ok())
        {
            if parsed > 0 {
                *likes = Some(parsed);
            }
        }
    }
}

fn validate_youtube_link(raw: &str) -> Option<Url> {
    if raw.len() > 8192 || raw.chars().any(char::is_whitespace) {
        return None;
    }
    let parsed = Url::parse(raw).ok()?;
    if !matches!(parsed.scheme(), "http" | "https") {
        return None;
    }
    if !parsed.username().is_empty() || parsed.password().is_some() {
        return None;
    }
    let host = parsed.host_str()?.to_ascii_lowercase();
    if host == "youtube.com" || host.ends_with(".youtube.com") {
        Some(parsed)
    } else {
        None
    }
}

pub fn merge_youtube_works(
    videos: Vec<GatewayWork>,
    shorts: Vec<GatewayWork>,
    rss: Vec<GatewayWork>,
) -> Vec<GatewayWork> {
    let mut order: Vec<String> = Vec::new();
    let mut by_id: HashMap<String, GatewayWork> = HashMap::new();

    let mut insert = |work: GatewayWork, from_rss: bool| {
        if let Some(existing) = by_id.get_mut(&work.id) {
            let preferred_url = if work.url.as_deref().is_some_and(|u| u.contains("/shorts/")) {
                work.url.clone()
            } else if existing
                .url
                .as_deref()
                .is_some_and(|u| u.contains("/shorts/"))
            {
                existing.url.clone()
            } else if from_rss {
                existing.url.clone().or(work.url)
            } else {
                work.url.or_else(|| existing.url.clone())
            };

            let preferred_date: Option<DateTime<Utc>> = if from_rss {
                work.published_at.or(existing.published_at)
            } else {
                existing.published_at.or(work.published_at)
            };

            let merged_views = match (existing.views, work.views) {
                (Some(a), Some(b)) => Some(a.max(b)),
                (a, b) => a.or(b),
            };
            let merged_likes = match (existing.likes, work.likes) {
                (Some(a), Some(b)) => Some(a.max(b)),
                (a, b) => a.or(b),
            };

            if existing.title.is_empty() && !work.title.is_empty() {
                existing.title = work.title;
            }
            existing.url = preferred_url;
            existing.published_at = preferred_date;
            existing.views = merged_views;
            existing.likes = merged_likes;
            if existing.comments.is_none() {
                existing.comments = work.comments;
            }
            if existing.shares.is_none() {
                existing.shares = work.shares;
            }
            if existing.collects.is_none() {
                existing.collects = work.collects;
            }
            if existing.cover_url.is_none() {
                existing.cover_url = work.cover_url;
            }
        } else {
            order.push(work.id.clone());
            by_id.insert(work.id.clone(), work);
        }
    };

    for w in videos {
        insert(w, false);
    }
    for w in shorts {
        insert(w, false);
    }
    for w in rss {
        insert(w, true);
    }

    let mut indexed: Vec<(usize, GatewayWork)> = order
        .into_iter()
        .filter_map(|id| by_id.remove(&id))
        .enumerate()
        .collect();

    indexed.sort_by(
        |(idx_a, a), (idx_b, b)| match (a.published_at, b.published_at) {
            (Some(da), Some(db)) if da != db => db.cmp(&da),
            (Some(_), None) => std::cmp::Ordering::Less,
            (None, Some(_)) => std::cmp::Ordering::Greater,
            _ => idx_a.cmp(idx_b),
        },
    );

    indexed.into_iter().map(|(_, w)| w).collect()
}
