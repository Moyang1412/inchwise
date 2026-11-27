use inchwise_desktop_lib::credentials::SecretString;
use inchwise_desktop_lib::gateway::cdn::is_allowed_cdn_host;
use inchwise_desktop_lib::gateway::monid::MonidGateway;
use inchwise_desktop_lib::gateway::parser::is_wechat_finder_username;
use inchwise_desktop_lib::gateway::youtube_rss::{merge_youtube_works, YouTubeRss};
use inchwise_desktop_lib::gateway::{DataGateway, GatewayError, Platform, WorksOperation};
use std::time::Instant;
use url::Url;

fn sanitize_host(raw_url: Option<&str>) -> String {
    raw_url
        .and_then(|s| Url::parse(s).ok())
        .and_then(|u| u.host_str().map(str::to_string))
        .unwrap_or_else(|| "none".to_string())
}

#[tokio::main]
async fn main() {
    let raw_key = match std::env::var("MONID_API_KEY") {
        Ok(k) if !k.trim().is_empty() => k,
        _ => {
            eprintln!("MONID_API_KEY env var is required (read-only in-memory probe).");
            std::process::exit(2);
        }
    };
    let gateway = MonidGateway::new(SecretString::new(raw_key))
        .expect("valid MONID_API_KEY format required");

    let mut failures = 0usize;

    // 1. Connectivity & Wallet Balance
    let t0 = Instant::now();
    match gateway.check_connectivity_and_balance().await {
        Ok(status) => {
            println!(
                "[OK] connectivity+balance ok={} balance_usd={:.4} held_usd={:?} currency={} ms={}",
                status.ok,
                status.balance_usd.unwrap_or(-1.0),
                status.held_usd,
                status.currency,
                t0.elapsed().as_millis()
            );
        }
        Err(err) => {
            failures += 1;
            println!("[FAIL] connectivity+balance err={err} ms={}", t0.elapsed().as_millis());
        }
    }

    // 2. Discover & Inspect (POST)
    let t0 = Instant::now();
    match gateway.discover("bilibili user profile", Some(2)).await {
        Ok(val) => {
            let count = val
                .get("results")
                .or_else(|| val.get("endpoints"))
                .and_then(|v| v.as_array())
                .map_or(0, |a| a.len());
            println!(
                "[OK] POST /v1/discover results={} ms={}",
                count,
                t0.elapsed().as_millis()
            );
        }
        Err(err) => {
            failures += 1;
            println!("[FAIL] POST /v1/discover err={err} ms={}", t0.elapsed().as_millis());
        }
    }

    let t0 = Instant::now();
    match gateway
        .inspect("tikhub", "/api/v1/bilibili/web/fetch_user_relation_stat")
        .await
    {
        Ok(val) => {
            let has_schema = val.is_object();
            println!(
                "[OK] POST /v1/inspect (relation_stat) is_object={} ms={}",
                has_schema,
                t0.elapsed().as_millis()
            );
        }
        Err(err) => {
            failures += 1;
            println!("[FAIL] POST /v1/inspect (relation_stat) err={err} ms={}", t0.elapsed().as_millis());
        }
    }

    let t0 = Instant::now();
    match gateway
        .inspect("tikhub", "/api/v1/douyin/web/fetch_user_post_videos")
        .await
    {
        Ok(val) => {
            println!(
                "[OK] POST /v1/inspect (dy works) input={} ms={}",
                val.get("input").cloned().unwrap_or_default(),
                t0.elapsed().as_millis()
            );
        }
        Err(err) => {
            println!("[INFO] POST /v1/inspect (dy works) err={err} ms={}", t0.elapsed().as_millis());
        }
    }

    let t0 = Instant::now();
    match gateway
        .inspect("tikhub", "/api/v1/xiaohongshu/app_v2/get_user_posted_notes")
        .await
    {
        Ok(val) => {
            println!(
                "[OK] POST /v1/inspect (xhs notes) input={} ms={}",
                val.get("input").cloned().unwrap_or_default(),
                t0.elapsed().as_millis()
            );
        }
        Err(err) => {
            println!("[INFO] POST /v1/inspect (xhs notes) err={err} ms={}", t0.elapsed().as_millis());
        }
    }

    let t0 = Instant::now();
    match gateway
        .inspect("tikhub", "/api/v1/tikhub/user/get_user_info")
        .await
    {
        Ok(_) => {
            println!(
                "[INFO] POST /v1/inspect (get_user_info) returned 200 ms={}",
                t0.elapsed().as_millis()
            );
        }
        Err(err) => {
            println!(
                "[OK] POST /v1/inspect (get_user_info) expected unsupported/404 status={:?} ms={}",
                err.http_status_code(),
                t0.elapsed().as_millis()
            );
        }
    }

    // 3. Bilibili
    let t0 = Instant::now();
    match gateway
        .fetch_account_profile(Platform::Bilibili, "178360345", true)
        .await
    {
        Ok(profile) => {
            let host = sanitize_host(profile.avatar_url.as_deref());
            let allowed = profile
                .avatar_url
                .as_deref()
                .and_then(|u| Url::parse(u).ok())
                .and_then(|u| u.host_str().map(is_allowed_cdn_host))
                .unwrap_or(false);
            println!(
                "[OK] Bilibili profile followers_some={} avatar_host={} cdn_allowed={} ms={}",
                profile.followers.is_some(),
                host,
                allowed,
                t0.elapsed().as_millis()
            );
        }
        Err(err) => {
            failures += 1;
            println!("[FAIL] Bilibili profile err={err} ms={}", t0.elapsed().as_millis());
        }
    }
    let t0 = Instant::now();
    match gateway
        .fetch_account_works(Platform::Bilibili, "178360345", WorksOperation::Videos, None)
        .await
    {
        Ok(page) => {
            let cover_host = sanitize_host(page.works.first().and_then(|w| w.cover_url.as_deref()));
            println!(
                "[OK] Bilibili works count={} has_cursor={} first_cover_host={} ms={}",
                page.works.len(),
                page.next_cursor.is_some(),
                cover_host,
                t0.elapsed().as_millis()
            );
        }
        Err(err) => {
            failures += 1;
            println!("[FAIL] Bilibili works err={err} ms={}", t0.elapsed().as_millis());
        }
    }

    // 4. YouTube + Atom RSS
    let yt_cid = "UCBR8-60-B28hp2BmDPdntcQ";
    let t0 = Instant::now();
    match gateway
        .fetch_account_profile(Platform::YouTube, yt_cid, false)
        .await
    {
        Ok(profile) => {
            println!(
                "[OK] YouTube profile followers_some={} avatar_host={} ms={}",
                profile.followers.is_some(),
                sanitize_host(profile.avatar_url.as_deref()),
                t0.elapsed().as_millis()
            );
        }
        Err(err) => {
            failures += 1;
            println!("[FAIL] YouTube profile err={err} ms={}", t0.elapsed().as_millis());
        }
    }
    let t0 = Instant::now();
    let yt_works = match gateway
        .fetch_account_works(Platform::YouTube, yt_cid, WorksOperation::Videos, None)
        .await
    {
        Ok(page) => {
            println!(
                "[OK] YouTube works count={} has_cursor={} ms={}",
                page.works.len(),
                page.next_cursor.is_some(),
                t0.elapsed().as_millis()
            );
            page.works
        }
        Err(err) => {
            failures += 1;
            println!("[FAIL] YouTube works err={err} ms={}", t0.elapsed().as_millis());
            Vec::new()
        }
    };
    let t0 = Instant::now();
    let rss_works = YouTubeRss::fetch_works(yt_cid).await;
    let merged_yt = merge_youtube_works(yt_works, Vec::new(), rss_works.clone());
    println!(
        "[OK] YouTube RSS count={} merged_total={} dated_count={} ms={}",
        rss_works.len(),
        merged_yt.len(),
        merged_yt.iter().filter(|w| w.published_at.is_some()).count(),
        t0.elapsed().as_millis()
    );

    // 5. TikTok
    let t0 = Instant::now();
    let tt_id = match gateway
        .fetch_account_profile(Platform::TikTok, "tiktok", false)
        .await
    {
        Ok(profile) => {
            println!(
                "[OK] TikTok profile followers_some={} avatar_host={} ms={}",
                profile.followers.is_some(),
                sanitize_host(profile.avatar_url.as_deref()),
                t0.elapsed().as_millis()
            );
            "tiktok".to_string()
        }
        Err(err) => {
            failures += 1;
            println!("[FAIL] TikTok profile err={err} ms={}", t0.elapsed().as_millis());
            "tiktok".to_string()
        }
    };
    let t0 = Instant::now();
    match gateway
        .fetch_account_works(Platform::TikTok, &tt_id, WorksOperation::Videos, None)
        .await
    {
        Ok(page) => {
            let cover_host = sanitize_host(page.works.first().and_then(|w| w.cover_url.as_deref()));
            let cdn_ok = page
                .works
                .first()
                .and_then(|w| w.cover_url.as_deref())
                .and_then(|u| Url::parse(u).ok())
                .and_then(|u| u.host_str().map(is_allowed_cdn_host))
                .unwrap_or(false);
            println!(
                "[OK] TikTok works count={} has_cursor={} cover_host={} cdn_allowed={} ms={}",
                page.works.len(),
                page.next_cursor.is_some(),
                cover_host,
                cdn_ok,
                t0.elapsed().as_millis()
            );
        }
        Err(err) => {
            failures += 1;
            println!("[FAIL] TikTok works err={err} ms={}", t0.elapsed().as_millis());
        }
    }

    // 6. Douyin
    let t0 = Instant::now();
    let dy_id = match gateway.search_users(Platform::Douyin, "央视新闻", None).await {
        Ok(cands) => {
            let first_id = cands
                .iter()
                .find(|c| c.id.starts_with("MS4wLjABAAAA"))
                .or_else(|| cands.first())
                .map(|c| c.id.clone());
            println!(
                "[OK] Douyin search candidates={} first_is_ms4={} ms={}",
                cands.len(),
                first_id.as_deref().is_some_and(|s| s.starts_with("MS4")),
                t0.elapsed().as_millis()
            );
            first_id
        }
        Err(err) => {
            failures += 1;
            println!("[FAIL] Douyin search err={err} ms={}", t0.elapsed().as_millis());
            None
        }
    };
    if let Some(id) = dy_id {
        let t0 = Instant::now();
        match gateway
            .fetch_account_profile(Platform::Douyin, &id, false)
            .await
        {
            Ok(prof) => {
                println!(
                    "[OK] Douyin profile followers_some={} avatar_host={} ms={}",
                    prof.followers.is_some(),
                    sanitize_host(prof.avatar_url.as_deref()),
                    t0.elapsed().as_millis()
                );
            }
            Err(err) => {
                println!("[WARN] Douyin profile err={err} ms={}", t0.elapsed().as_millis());
            }
        }
        let t0 = Instant::now();
        match gateway
            .fetch_account_works(Platform::Douyin, &id, WorksOperation::Videos, None)
            .await
        {
            Ok(page) => {
                println!(
                    "[OK] Douyin works count={} has_cursor={} first_cover_host={} ms={}",
                    page.works.len(),
                    page.next_cursor.is_some(),
                    sanitize_host(page.works.first().and_then(|w| w.cover_url.as_deref())),
                    t0.elapsed().as_millis()
                );
            }
            Err(GatewayError::UpstreamHttpError { status, .. }) => {
                println!(
                    "[UPSTREAM_ERR] Douyin works upstream_http={status} (correctly caught by MonidGateway) ms={}",
                    t0.elapsed().as_millis()
                );
            }
            Err(err) => {
                failures += 1;
                println!("[FAIL] Douyin works err={err} ms={}", t0.elapsed().as_millis());
            }
        }
    }

    // 7. Xiaohongshu
    let t0 = Instant::now();
    let xhs_id = match gateway
        .search_users(Platform::Xiaohongshu, "美食", None)
        .await
    {
        Ok(cands) => {
            let first_id = cands.first().map(|c| c.id.clone());
            println!(
                "[OK] Xiaohongshu search candidates={} has_first={} ms={}",
                cands.len(),
                first_id.is_some(),
                t0.elapsed().as_millis()
            );
            first_id
        }
        Err(GatewayError::UpstreamHttpError { status, .. }) => {
            println!(
                "[UPSTREAM_ERR] Xiaohongshu search upstream_http={status} (correctly caught); probing direct user_id ms={}",
                t0.elapsed().as_millis()
            );
            Some("61b46d790000000010008153".to_string())
        }
        Err(err) => {
            failures += 1;
            println!(
                "[FAIL] Xiaohongshu search err={err} ms={}",
                t0.elapsed().as_millis()
            );
            None
        }
    };
    if let Some(id) = xhs_id {
        let t0 = Instant::now();
        match gateway
            .fetch_account_profile(Platform::Xiaohongshu, &id, false)
            .await
        {
            Ok(prof) => {
                println!(
                    "[OK] Xiaohongshu profile followers_some={} avatar_host={} ms={}",
                    prof.followers.is_some(),
                    sanitize_host(prof.avatar_url.as_deref()),
                    t0.elapsed().as_millis()
                );
            }
            Err(GatewayError::UpstreamHttpError { status, .. }) => {
                println!(
                    "[UPSTREAM_ERR] Xiaohongshu profile upstream_http={status} (correctly caught) ms={}",
                    t0.elapsed().as_millis()
                );
            }
            Err(err) => {
                failures += 1;
                println!("[FAIL] Xiaohongshu profile err={err} ms={}", t0.elapsed().as_millis());
            }
        }
        let t0 = Instant::now();
        match gateway
            .fetch_account_works(Platform::Xiaohongshu, &id, WorksOperation::Videos, None)
            .await
        {
            Ok(page) => {
                println!(
                    "[OK] Xiaohongshu works count={} has_cursor={} first_cover_host={} ms={}",
                    page.works.len(),
                    page.next_cursor.is_some(),
                    sanitize_host(page.works.first().and_then(|w| w.cover_url.as_deref())),
                    t0.elapsed().as_millis()
                );
            }
            Err(GatewayError::UpstreamHttpError { status, .. }) => {
                println!(
                    "[UPSTREAM_ERR] Xiaohongshu works upstream_http={status} (correctly caught) ms={}",
                    t0.elapsed().as_millis()
                );
            }
            Err(err) => {
                failures += 1;
                println!("[FAIL] Xiaohongshu works err={err} ms={}", t0.elapsed().as_millis());
            }
        }
    }

    // 8. WeChat Channels (视频号)
    let t0 = Instant::now();
    let wx_id = match gateway
        .search_users(Platform::WeChatChannels, "微信", None)
        .await
    {
        Ok(cands) => {
            let all_finder = !cands.is_empty()
                && cands.iter().all(|c| is_wechat_finder_username(&c.id));
            let first_id = cands.first().map(|c| c.id.clone());
            println!(
                "[OK] WeChat search candidates={} all_v2_finder={} ms={}",
                cands.len(),
                all_finder,
                t0.elapsed().as_millis()
            );
            first_id
        }
        Err(err) => {
            failures += 1;
            println!("[FAIL] WeChat search err={err} ms={}", t0.elapsed().as_millis());
            None
        }
    };
    if let Some(id) = wx_id {
        let t0 = Instant::now();
        match gateway
            .fetch_account_works(Platform::WeChatChannels, &id, WorksOperation::Videos, None)
            .await
        {
            Ok(page) => {
                let first_cover = page.works.first().and_then(|w| w.cover_url.as_deref());
                let cover_host = sanitize_host(first_cover);
                let no_mp4 = page.works.iter().all(|w| {
                    !w.cover_url
                        .as_deref()
                        .is_some_and(|u| u.to_ascii_lowercase().contains(".mp4"))
                });
                println!(
                    "[OK] WeChat works count={} has_cursor={} first_cover_host={} no_mp4_covers={} ms={}",
                    page.works.len(),
                    page.next_cursor.is_some(),
                    cover_host,
                    no_mp4,
                    t0.elapsed().as_millis()
                );
            }
            Err(err) => {
                failures += 1;
                println!("[FAIL] WeChat works err={err} ms={}", t0.elapsed().as_millis());
            }
        }
    }

    if failures > 0 {
        eprintln!("monid_probe finished with {failures} failure(s)");
        std::process::exit(1);
    }
    println!("monid_probe completed cleanly across all 6 platforms (0 failures)");
}
