use serde::{Deserialize, Serialize};

const MAX_EXCERPT_CHARS: usize = 220;
const MAX_TITLE_CHARS: usize = 240;
const MAX_AUTHOR_CHARS: usize = 100;
const MAX_DATE_CHARS: usize = 32;
const MAX_SLUG_CHARS: usize = 128;
const MAX_URL_BYTES: usize = 2048;

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq, Eq)]
pub struct Article {
    pub id: String,
    pub title: String,
    pub date: String,
    pub author: String,
    pub excerpt: String,
    pub url: String,
    pub category: String,
    pub is_read: bool,
}

fn is_disallowed_invisible_or_control(ch: char) -> bool {
    ch.is_control()
        || matches!(
            ch,
            '\u{00ad}'
                | '\u{200b}'..='\u{200f}'
                | '\u{2028}'..='\u{202e}'
                | '\u{2060}'..='\u{2069}'
                | '\u{feff}'
        )
}

pub fn truncate_chars(input: &str, max_chars: usize) -> String {
    if max_chars == 0 {
        return String::new();
    }
    let mut iter = input.chars();
    let count = iter.clone().count();
    if count <= max_chars {
        return input.to_string();
    }
    if max_chars <= 3 {
        return input.chars().take(max_chars).collect();
    }
    let mut out: String = iter.by_ref().take(max_chars - 3).collect();
    out.push_str("...");
    out
}

fn decode_named_or_numeric_entity(entity: &str) -> Option<String> {
    if let Some(num) = entity
        .strip_prefix("#x")
        .or_else(|| entity.strip_prefix("#X"))
    {
        if num.is_empty() || num.len() > 6 || !num.chars().all(|c| c.is_ascii_hexdigit()) {
            return None;
        }
        let code = u32::from_str_radix(num, 16).ok()?;
        let ch = char::from_u32(code)?;
        if is_disallowed_invisible_or_control(ch) {
            return Some(String::new());
        }
        return Some(ch.to_string());
    }
    if let Some(num) = entity.strip_prefix('#') {
        if num.is_empty() || num.len() > 7 || !num.chars().all(|c| c.is_ascii_digit()) {
            return None;
        }
        let code = num.parse::<u32>().ok()?;
        let ch = char::from_u32(code)?;
        if is_disallowed_invisible_or_control(ch) {
            return Some(String::new());
        }
        return Some(ch.to_string());
    }

    let decoded = match entity {
        "lt" => "<",
        "gt" => ">",
        "quot" => "\"",
        "amp" => "&",
        "apos" => "'",
        "nbsp" => " ",
        "ndash" => "–",
        "mdash" => "—",
        "hellip" => "…",
        "lsquo" => "'",
        "rsquo" => "'",
        "ldquo" => "\"",
        "rdquo" => "\"",
        "bull" => "•",
        "copy" => "©",
        "reg" => "®",
        "trade" => "™",
        _ => return None,
    };
    Some(decoded.to_string())
}

/// Single-pass entity decoder so double-encoded sequences like `&amp;lt;`
/// decode strictly once to `&lt;` instead of `<`.
fn decode_entities_single_pass(input: &str) -> String {
    let mut out = String::with_capacity(input.len());
    let mut rest = input;

    while let Some(amp_idx) = rest.find('&') {
        out.push_str(&rest[..amp_idx]);
        let after_amp = &rest[amp_idx + 1..];
        if let Some(semi_idx) = after_amp.find(';') {
            if semi_idx > 0 && semi_idx <= 12 {
                let candidate = &after_amp[..semi_idx];
                if let Some(decoded) = decode_named_or_numeric_entity(candidate) {
                    out.push_str(&decoded);
                    rest = &after_amp[semi_idx + 1..];
                    continue;
                }
            }
        }
        out.push('&');
        rest = after_amp;
    }

    out.push_str(rest);
    out
}

fn is_drop_content_tag(tag_name: &str) -> bool {
    matches!(
        tag_name,
        "script" | "style" | "noscript" | "iframe" | "object" | "svg" | "math" | "template"
    )
}

fn is_spacing_tag(tag_name: &str) -> bool {
    matches!(
        tag_name,
        "p" | "br"
            | "div"
            | "li"
            | "tr"
            | "td"
            | "th"
            | "h1"
            | "h2"
            | "h3"
            | "h4"
            | "h5"
            | "h6"
            | "blockquote"
            | "pre"
            | "hr"
            | "section"
            | "article"
            | "header"
            | "footer"
    )
}

fn strip_html_tags_and_unsafe_blocks(input: &str) -> String {
    let bytes = input.as_bytes();
    let len = bytes.len();
    let mut i = 0;
    let mut out = String::with_capacity(len);
    let mut skip_until_tag: Option<&'static str> = None;

    while i < len {
        if let Some(ch_start) = input[i..].find('<') {
            let lt_pos = i + ch_start;
            if skip_until_tag.is_none() {
                out.push_str(&input[i..lt_pos]);
            }

            let after_lt = &input[lt_pos + 1..];

            // HTML comment: <!-- ... -->
            if let Some(comment_body) = after_lt.strip_prefix("!--") {
                if let Some(end_idx) = comment_body.find("-->") {
                    i = lt_pos + 4 + end_idx + 3;
                } else {
                    // Unclosed comment: drop remainder safely.
                    break;
                }
                continue;
            }

            // Check if this looks like an actual HTML/XML tag or processing instruction
            let first = after_lt.chars().next();
            let is_tag_start = matches!(
                first,
                Some(c) if c.is_ascii_alphabetic() || c == '/' || c == '!' || c == '?'
            );
            if !is_tag_start {
                if skip_until_tag.is_none() {
                    out.push('<');
                }
                i = lt_pos + 1;
                continue;
            }

            // Find closing '>' respecting quoted attribute values
            let mut quote: Option<u8> = None;
            let mut gt_offset: Option<usize> = None;
            for (off, &b) in after_lt.as_bytes().iter().enumerate() {
                match quote {
                    Some(q) if b == q => quote = None,
                    Some(_) => {}
                    None if b == b'"' || b == b'\'' => quote = Some(b),
                    None if b == b'>' => {
                        gt_offset = Some(off);
                        break;
                    }
                    None => {}
                }
            }

            let Some(gt_rel) = gt_offset else {
                // Unclosed tag: drop remainder safely.
                break;
            };

            let tag_inner = after_lt[..gt_rel].trim();
            let is_closing = tag_inner.starts_with('/');
            let is_self_closing = !is_closing && tag_inner.ends_with('/');
            let name_part = tag_inner.trim_start_matches('/').trim_end_matches('/');
            let tag_name: String = name_part
                .chars()
                .take_while(|c| c.is_ascii_alphanumeric() || *c == ':' || *c == '-')
                .collect::<String>()
                .to_ascii_lowercase();

            if let Some(active_drop) = skip_until_tag {
                if is_closing && tag_name == active_drop {
                    skip_until_tag = None;
                    out.push(' ');
                }
            } else if !is_closing && !is_self_closing && is_drop_content_tag(&tag_name) {
                skip_until_tag = match tag_name.as_str() {
                    "script" => Some("script"),
                    "style" => Some("style"),
                    "noscript" => Some("noscript"),
                    "iframe" => Some("iframe"),
                    "object" => Some("object"),
                    "svg" => Some("svg"),
                    "math" => Some("math"),
                    "template" => Some("template"),
                    _ => None,
                };
            } else if is_spacing_tag(&tag_name) {
                out.push(' ');
            }

            i = lt_pos + 1 + gt_rel + 1;
        } else {
            if skip_until_tag.is_none() {
                out.push_str(&input[i..]);
            }
            break;
        }
    }

    out
}

pub fn sanitize_plain_text(input: &str, max_chars: usize) -> String {
    let mut cleaned = String::with_capacity(input.len());
    for ch in input.chars() {
        if ch.is_whitespace() {
            cleaned.push(' ');
        } else if !is_disallowed_invisible_or_control(ch) {
            cleaned.push(ch);
        }
    }
    let collapsed = cleaned.split_whitespace().collect::<Vec<&str>>().join(" ");
    truncate_chars(&collapsed, max_chars)
}

pub fn strip_html_and_clean(input: &str) -> String {
    // Decode XML/HTML entities once so escaped markup like `&lt;script&gt;`
    // from Atom feeds is recognized and stripped safely.
    let decoded = decode_entities_single_pass(input);
    let stripped = strip_html_tags_and_unsafe_blocks(&decoded);
    // Decode any entities that were originally double-escaped inside HTML text
    // (safe because output is strictly plain text, never rendered as HTML/RichText).
    let plain = decode_entities_single_pass(&stripped);
    sanitize_plain_text(&plain, MAX_EXCERPT_CHARS)
}

pub fn is_safe_https_url(raw: &str) -> bool {
    if raw.is_empty() || raw.len() > MAX_URL_BYTES {
        return false;
    }
    if raw
        .chars()
        .any(|c| c.is_whitespace() || is_disallowed_invisible_or_control(c) || c == '\\')
    {
        return false;
    }

    // Strict case-insensitive https:// prefix
    let Some(prefix) = raw.get(..8) else {
        return false;
    };
    if !prefix.eq_ignore_ascii_case("https://") {
        return false;
    }
    let rest = &raw[8..];
    if rest.is_empty() {
        return false;
    }

    let authority_end = rest.find(['/', '?', '#']).unwrap_or(rest.len());
    let authority = &rest[..authority_end];
    if authority.is_empty() || authority.contains('@') {
        return false;
    }

    let (host, port_opt) = match authority.rsplit_once(':') {
        Some((h, p)) => (h, Some(p)),
        None => (authority, None),
    };

    if host.is_empty() || host.len() > 253 {
        return false;
    }
    if host.starts_with('.') || host.ends_with('.') || host.contains("..") {
        return false;
    }
    for label in host.split('.') {
        if label.is_empty()
            || label.len() > 63
            || label.starts_with('-')
            || label.ends_with('-')
            || !label.chars().all(|c| c.is_ascii_alphanumeric() || c == '-')
        {
            return false;
        }
    }

    if let Some(port_str) = port_opt {
        if port_str.is_empty()
            || port_str.len() > 5
            || !port_str.chars().all(|c| c.is_ascii_digit())
        {
            return false;
        }
        let Ok(port) = port_str.parse::<u32>() else {
            return false;
        };
        if port == 0 || port > 65535 {
            return false;
        }
    }

    true
}

fn sanitize_slug(raw: &str, fallback: &str) -> String {
    let mut slug: String = raw
        .chars()
        .map(|c| {
            if c.is_ascii_alphanumeric() || c == '.' || c == '_' || c == '-' {
                c
            } else {
                '-'
            }
        })
        .collect();
    while slug.contains("--") {
        slug = slug.replace("--", "-");
    }
    let trimmed = slug.trim_matches(['-', '.']);
    let base = if trimmed.is_empty() { fallback } else { trimmed };
    base.chars().take(MAX_SLUG_CHARS).collect()
}

pub fn is_version_tag(s: &str) -> bool {
    let mut chars = s.trim().chars();
    matches!(chars.next(), Some('v' | 'V')) && matches!(chars.next(), Some(c) if c.is_ascii_digit())
}

pub fn parse_rfc822_date(date_str: &str) -> String {
    let cleaned = sanitize_plain_text(date_str, MAX_DATE_CHARS);
    let parts: Vec<&str> = cleaned.split_whitespace().collect();
    if parts.len() >= 4 {
        let (day_str, month_str, year_str) = if parts[0].ends_with(',') {
            (parts[1], parts[2], parts[3])
        } else {
            (parts[0], parts[1], parts[2])
        };

        let day = match day_str.parse::<u32>() {
            Ok(d) if (1..=31).contains(&d) => format!("{:02}", d),
            _ => return cleaned,
        };

        let month = match month_str.to_lowercase().as_str() {
            "jan" => "01",
            "feb" => "02",
            "mar" => "03",
            "apr" => "04",
            "may" => "05",
            "jun" => "06",
            "jul" => "07",
            "aug" => "08",
            "sep" => "09",
            "oct" => "10",
            "nov" => "11",
            "dec" => "12",
            _ => return cleaned,
        };

        let year = year_str.trim();
        if year.len() == 4 && year.chars().all(|c| c.is_ascii_digit()) {
            return format!("{}-{}-{}", year, month, day);
        }
    }

    cleaned
}

pub fn parse_iso_date(date_str: &str) -> String {
    let cleaned = sanitize_plain_text(date_str, MAX_DATE_CHARS);
    let candidate = cleaned.split('T').next().unwrap_or(&cleaned);
    let bytes = candidate.as_bytes();
    if bytes.len() >= 10
        && bytes[0..4].iter().all(u8::is_ascii_digit)
        && bytes[4] == b'-'
        && bytes[5..7].iter().all(u8::is_ascii_digit)
        && bytes[7] == b'-'
        && bytes[8..10].iter().all(u8::is_ascii_digit)
    {
        return candidate[..10].to_string();
    }
    cleaned
}

pub fn detect_category(title: &str, is_release_feed: bool) -> String {
    if is_release_feed
        || is_version_tag(title)
        || title.contains("Release")
        || title.contains("Sürüm")
    {
        return "Release".to_string();
    }

    let lower = title.to_lowercase();
    if lower.contains("foundation")
        || lower.contains("patron")
        || lower.contains("patronage")
        || lower.contains("funding")
        || lower.contains("dollar")
        || lower.contains("raises")
        || lower.contains("tokens")
    {
        "Foundation".to_string()
    } else if lower.contains("quattro")
        || lower.contains("redesign")
        || lower.contains("download")
        || lower.contains("iso")
        || lower.contains("air")
    {
        "Distro".to_string()
    } else if lower.contains("plugin")
        || lower.contains("competition")
        || lower.contains("mise")
        || lower.contains("quickshell")
        || lower.contains("hyprland")
        || lower.contains("sponsor")
    {
        "Ecosystem".to_string()
    } else if lower.contains("meetup")
        || lower.contains("ranger")
        || lower.contains("core team")
        || lower.contains("hire")
        || lower.contains("team")
    {
        "Community".to_string()
    } else {
        "News".to_string()
    }
}

fn find_element_blocks<'a>(xml: &'a str, tag: &str) -> Vec<&'a str> {
    let mut blocks = Vec::new();
    let needle = format!("<{}", tag);
    let close = format!("</{}>", tag);
    let mut offset = 0;

    while let Some(pos) = xml[offset..].find(&needle) {
        let start = offset + pos;
        let after_name = start + needle.len();
        let Some(next_ch) = xml[after_name..].chars().next() else {
            break;
        };
        if next_ch != '>' && !next_ch.is_ascii_whitespace() {
            offset = after_name;
            continue;
        }
        let Some(gt_rel) = xml[after_name..].find('>') else {
            break;
        };
        let open_end = after_name + gt_rel;
        if xml[after_name..open_end].trim_end().ends_with('/') {
            offset = open_end + 1;
            continue;
        }
        let content_start = open_end + 1;
        if let Some(end_rel) = xml[content_start..].find(&close) {
            blocks.push(&xml[content_start..content_start + end_rel]);
            offset = content_start + end_rel + close.len();
        } else {
            break;
        }
    }

    blocks
}

fn unwrap_cdata(inner: &str) -> (String, bool) {
    let trimmed = inner.trim();
    if trimmed.len() >= 12 && trimmed.starts_with("<![CDATA[") && trimmed.ends_with("]]>") {
        return (trimmed[9..trimmed.len() - 3].trim().to_string(), true);
    }
    (trimmed.to_string(), false)
}

fn extract_xml_tag_with_cdata(block: &str, tag: &str) -> (String, bool) {
    let needle = format!("<{}", tag);
    let close_tag = format!("</{}>", tag);
    let mut offset = 0;

    while let Some(pos) = block[offset..].find(&needle) {
        let start = offset + pos;
        let after_name = start + needle.len();
        let Some(next_ch) = block[after_name..].chars().next() else {
            break;
        };
        if next_ch != '>' && next_ch != '/' && !next_ch.is_ascii_whitespace() {
            offset = after_name;
            continue;
        }
        let Some(gt_rel) = block[after_name..].find('>') else {
            break;
        };
        let open_end = after_name + gt_rel;
        if block[after_name..open_end].trim_end().ends_with('/') {
            return (String::new(), false);
        }
        let content_start = open_end + 1;
        if let Some(end_rel) = block[content_start..].find(&close_tag) {
            return unwrap_cdata(&block[content_start..content_start + end_rel]);
        }
        break;
    }

    (String::new(), false)
}

#[cfg(test)]
pub fn extract_xml_tag(block: &str, tag: &str) -> String {
    extract_xml_tag_with_cdata(block, tag).0
}

fn extract_attr(attrs: &str, name: &str) -> Option<String> {
    let bytes = attrs.as_bytes();
    let mut i = 0;

    while i < bytes.len() {
        while i < bytes.len() && bytes[i].is_ascii_whitespace() {
            i += 1;
        }
        let key_start = i;
        while i < bytes.len() && (bytes[i].is_ascii_alphanumeric() || bytes[i] == b'-' || bytes[i] == b':') {
            i += 1;
        }
        if i == key_start {
            i += 1;
            continue;
        }
        let key = &attrs[key_start..i];
        while i < bytes.len() && bytes[i].is_ascii_whitespace() {
            i += 1;
        }
        if i >= bytes.len() || bytes[i] != b'=' {
            continue;
        }
        i += 1;
        while i < bytes.len() && bytes[i].is_ascii_whitespace() {
            i += 1;
        }
        if i >= bytes.len() {
            break;
        }
        let quote = bytes[i];
        if quote != b'"' && quote != b'\'' {
            continue;
        }
        i += 1;
        let val_start = i;
        while i < bytes.len() && bytes[i] != quote {
            i += 1;
        }
        if i >= bytes.len() {
            break;
        }
        let val = &attrs[val_start..i];
        i += 1;
        if key.eq_ignore_ascii_case(name) {
            return Some(decode_entities_single_pass(val));
        }
    }

    None
}

fn extract_atom_link(entry_content: &str) -> String {
    let mut fallback = String::new();
    let mut offset = 0;

    while let Some(pos) = entry_content[offset..].find("<link") {
        let start = offset + pos;
        let after_name = start + 5;
        let Some(next_ch) = entry_content[after_name..].chars().next() else {
            break;
        };
        if !next_ch.is_ascii_whitespace() && next_ch != '/' && next_ch != '>' {
            offset = after_name;
            continue;
        }
        let Some(gt_rel) = entry_content[after_name..].find('>') else {
            break;
        };
        let attrs = entry_content[after_name..after_name + gt_rel].trim_end_matches('/');
        offset = after_name + gt_rel + 1;

        let Some(href) = extract_attr(attrs, "href") else {
            continue;
        };
        let trimmed = href.trim();
        if !is_safe_https_url(trimmed) {
            continue;
        }
        let rel = extract_attr(attrs, "rel").unwrap_or_default();
        if rel.is_empty() || rel.eq_ignore_ascii_case("alternate") {
            return trimmed.to_string();
        }
        if fallback.is_empty() {
            fallback = trimmed.to_string();
        }
    }

    fallback
}

fn clean_xml_field(raw: &str, is_cdata: bool, max_chars: usize) -> String {
    let decoded = if is_cdata {
        raw.to_string()
    } else {
        decode_entities_single_pass(raw)
    };
    let stripped = strip_html_tags_and_unsafe_blocks(&decoded);
    sanitize_plain_text(&stripped, max_chars)
}

fn clean_xml_excerpt(raw: &str, is_cdata: bool) -> String {
    if is_cdata {
        let stripped = strip_html_tags_and_unsafe_blocks(raw);
        let plain = decode_entities_single_pass(&stripped);
        sanitize_plain_text(&plain, MAX_EXCERPT_CHARS)
    } else {
        strip_html_and_clean(raw)
    }
}

pub fn parse_rss(xml: &str) -> Vec<Article> {
    let mut articles = Vec::new();

    for item_content in find_element_blocks(xml, "item") {
        let (title_raw, title_cdata) = extract_xml_tag_with_cdata(item_content, "title");
        let title = clean_xml_field(&title_raw, title_cdata, MAX_TITLE_CHARS);
        if title.is_empty() {
            continue;
        }

        let (link_raw, link_cdata) = extract_xml_tag_with_cdata(item_content, "link");
        let link_decoded = if link_cdata {
            link_raw
        } else {
            decode_entities_single_pass(&link_raw)
        };
        let link_trimmed = link_decoded.trim();
        let link = if is_safe_https_url(link_trimmed) {
            link_trimmed.to_string()
        } else {
            String::new()
        };

        let (pub_date_raw, _) = extract_xml_tag_with_cdata(item_content, "pubDate");
        let date = parse_rfc822_date(&pub_date_raw);

        let (mut author_raw, mut author_cdata) =
            extract_xml_tag_with_cdata(item_content, "dc:creator");
        if author_raw.is_empty() {
            (author_raw, author_cdata) = extract_xml_tag_with_cdata(item_content, "author");
        }
        let mut author = clean_xml_field(&author_raw, author_cdata, MAX_AUTHOR_CHARS);
        if author.is_empty() {
            author = "Omacom".to_string();
        }

        let (mut desc_raw, mut desc_cdata) = extract_xml_tag_with_cdata(item_content, "description");
        if desc_raw.is_empty() {
            (desc_raw, desc_cdata) = extract_xml_tag_with_cdata(item_content, "content:encoded");
        }
        let excerpt = clean_xml_excerpt(&desc_raw, desc_cdata);

        let slug_source = if !link.is_empty() {
            link.trim_end_matches('/')
                .split('/')
                .next_back()
                .unwrap_or("news")
        } else {
            &title
        };
        let slug = sanitize_slug(slug_source, "news");
        let category = detect_category(&title, false);

        articles.push(Article {
            id: format!("news-{}", slug),
            title,
            date,
            author,
            excerpt,
            url: link,
            category,
            is_read: false,
        });
    }

    articles
}

pub fn parse_atom_releases(xml: &str) -> Vec<Article> {
    let mut articles = Vec::new();

    for entry_content in find_element_blocks(xml, "entry") {
        let (title_raw, title_cdata) = extract_xml_tag_with_cdata(entry_content, "title");
        let title = clean_xml_field(&title_raw, title_cdata, MAX_TITLE_CHARS);
        if title.is_empty() {
            continue;
        }

        let link = extract_atom_link(entry_content);
        let (updated_raw, _) = extract_xml_tag_with_cdata(entry_content, "updated");
        let date = parse_iso_date(&updated_raw);

        let (author_block, _) = extract_xml_tag_with_cdata(entry_content, "author");
        let (author_raw, author_cdata) = extract_xml_tag_with_cdata(&author_block, "name");
        let mut author = clean_xml_field(&author_raw, author_cdata, MAX_AUTHOR_CHARS);
        if author.is_empty() {
            author = "omacom".to_string();
        }

        let (mut content_raw, mut content_cdata) =
            extract_xml_tag_with_cdata(entry_content, "content");
        if content_raw.is_empty() {
            (content_raw, content_cdata) = extract_xml_tag_with_cdata(entry_content, "summary");
        }
        let excerpt = clean_xml_excerpt(&content_raw, content_cdata);

        let slug_source = if !link.is_empty() {
            link.trim_end_matches('/')
                .split('/')
                .next_back()
                .unwrap_or("release")
        } else {
            &title
        };
        let slug = sanitize_slug(slug_source, "release");

        articles.push(Article {
            id: format!("release-{}", slug),
            title,
            date,
            author,
            excerpt,
            url: link,
            category: "Release".to_string(),
            is_read: false,
        });
    }

    articles
}

pub fn get_default_articles() -> Vec<Article> {
    vec![
        Article {
            id: "release-v4.0.3".to_string(),
            title: "v4.0.3: Credit @Chainfire for the asdcontrol security report".to_string(),
            date: "2026-09-08".to_string(),
            author: "omacom".to_string(),
            excerpt: "Security fix and reporter credit for asdcontrol watchdog reboot. Omarchy sudo grant restricted. Upgrades live via Update > Omarchy.".to_string(),
            url: "https://github.com/omacom/omarchy/releases/tag/v4.0.3".to_string(),
            category: "Release".to_string(),
            is_read: false,
        },
        Article {
            id: "news-omacom-foundation-raises-another-half-a-million-dollars".to_string(),
            title: "Omacom Foundation raises another half a million dollars!".to_string(),
            date: "2026-09-07".to_string(),
            author: "DHH".to_string(),
            excerpt: "OpenRouter pledges $150,000 in tokens, Four Technologies commits $300,000 over three years, bringing total endowment to approximately $15.5 million.".to_string(),
            url: "https://omarchy.org/news/2026/09/omacom-foundation-raises-another-half-a-million-dollars".to_string(),
            category: "Foundation".to_string(),
            is_read: false,
        },
        Article {
            id: "news-omarchy-org-redesign-launches-with-29-languages".to_string(),
            title: "Omarchy.org redesign launches with 29 languages".to_string(),
            date: "2026-09-07".to_string(),
            author: "DHH".to_string(),
            excerpt: "A fun, retro, beautiful new home for Omarchy, with 29 languages and local domains around the world.".to_string(),
            url: "https://omarchy.org/news/2026/09/omarchy-org-redesign-launches-with-29-languages".to_string(),
            category: "Distro".to_string(),
            is_read: false,
        },
        Article {
            id: "news-omacom-foundation-secures-tokens-from-leading-labs".to_string(),
            title: "Omacom Foundation secures $1.95M in tokens from leading labs".to_string(),
            date: "2026-09-03".to_string(),
            author: "DHH".to_string(),
            excerpt: "Meta Superintelligence Labs joins as Founding Token Patron with $1.5M in tokens, and Anthropic joins with $450,000 in tokens.".to_string(),
            url: "https://omarchy.org/news/2026/09/omacom-foundation-secures-tokens-from-leading-labs".to_string(),
            category: "Foundation".to_string(),
            is_read: false,
        },
        Article {
            id: "news-omacom-foundation-accelerates-spending-goals".to_string(),
            title: "Omacom Foundation accelerates spending goals".to_string(),
            date: "2026-09-03".to_string(),
            author: "DHH".to_string(),
            excerpt: "Everything raised this year will be spent over the next three years to build out Wayland desktop ecosystem and core development.".to_string(),
            url: "https://omarchy.org/news/2026/09/omacom-foundation-accelerates-spending-goals".to_string(),
            category: "Foundation".to_string(),
            is_read: false,
        },
        Article {
            id: "news-omacom-patronage-is-open-to-everyone".to_string(),
            title: "Omarchy Patronage is now open to everyone".to_string(),
            date: "2026-09-03".to_string(),
            author: "DHH".to_string(),
            excerpt: "Patronage of the Omacom Foundation is now open to everyone in four tiers, each with its own badge and recognition.".to_string(),
            url: "https://omarchy.org/news/2026/09/omacom-patronage-is-open-to-everyone".to_string(),
            category: "Foundation".to_string(),
            is_read: false,
        },
        Article {
            id: "news-omacom-foundation-hires-krzysztof-wilczynski".to_string(),
            title: "Omacom Foundation hires kernel developer Krzysztof Wilczyński".to_string(),
            date: "2026-09-03".to_string(),
            author: "DHH".to_string(),
            excerpt: "The foundation's first full-time employee will lead the Omarchy Kernel work on performance, compatibility, and security.".to_string(),
            url: "https://omarchy.org/news/2026/09/omacom-foundation-hires-krzysztof-wilczynski".to_string(),
            category: "Community".to_string(),
            is_read: false,
        },
        Article {
            id: "news-quattro-crosses-200000-iso-downloads".to_string(),
            title: "Omarchy Quattro crosses 200,000 ISO downloads".to_string(),
            date: "2026-09-02".to_string(),
            author: "DHH".to_string(),
            excerpt: "Two hundred thousand Quattro ISOs downloaded in under 19 days across 215 countries and territories.".to_string(),
            url: "https://omarchy.org/news/2026/09/quattro-crosses-200000-iso-downloads".to_string(),
            category: "Distro".to_string(),
            is_read: false,
        },
        Article {
            id: "release-v4.0.2".to_string(),
            title: "v4.0.2: Security fixes validated by Omarchy Security team".to_string(),
            date: "2026-08-31".to_string(),
            author: "omacom".to_string(),
            excerpt: "Validated security fixes for core desktop infrastructure and package management. Update via Update > Omarchy.".to_string(),
            url: "https://github.com/omacom/omarchy/releases/tag/v4.0.2".to_string(),
            category: "Release".to_string(),
            is_read: false,
        },
        Article {
            id: "news-the-first-plugin-competition-winners".to_string(),
            title: "The first plugin competition winners".to_string(),
            date: "2026-08-28".to_string(),
            author: "DHH".to_string(),
            excerpt: "Radio Atlas, Omagotchi, and AirPods take the podium in the first Omarchy plugin competition across Security and Utility tracks.".to_string(),
            url: "https://omarchy.org/news/2026/08/the-first-plugin-competition-winners".to_string(),
            category: "Ecosystem".to_string(),
            is_read: false,
        },
        Article {
            id: "news-introducing-omarchy-air".to_string(),
            title: "Introducing Omarchy AIR".to_string(),
            date: "2026-08-28".to_string(),
            author: "DHH".to_string(),
            excerpt: "A six-month funded residency for the artists and designers who make Omarchy beautiful.".to_string(),
            url: "https://omarchy.org/news/2026/08/introducing-omarchy-air".to_string(),
            category: "Distro".to_string(),
            is_read: false,
        },
        Article {
            id: "news-introducing-the-omarchy-rangers".to_string(),
            title: "Introducing Omarchy Rangers".to_string(),
            date: "2026-08-27".to_string(),
            author: "DHH".to_string(),
            excerpt: "The first Omarchy Rangers are here to help people find their way and curate verified marketplace plugins.".to_string(),
            url: "https://omarchy.org/news/2026/08/introducing-the-omarchy-rangers".to_string(),
            category: "Community".to_string(),
            is_read: false,
        },
    ]
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_date_conversion() {
        assert_eq!(parse_rfc822_date("Mon, 07 Sep 2026 20:08:00 GMT"), "2026-09-07");
        assert_eq!(parse_rfc822_date("31 Aug 2026 13:20:00 GMT"), "2026-08-31");
        assert_eq!(parse_rfc822_date("99 Aug 2026 13:20:00 GMT"), "99 Aug 2026 13:20:00 GMT");
        assert_eq!(parse_iso_date("2026-09-08T16:49:55Z"), "2026-09-08");
        // Must not panic on multi-byte UTF-8 near byte index 10
        assert_eq!(parse_iso_date("şğüöıçİĞÜÖ"), "şğüöıçİĞÜÖ");
    }

    #[test]
    fn test_html_cleaner() {
        let raw = "<p>OpenRouter pledges $150,000 in tokens &amp; <a href=\"#\">patrons</a> join!</p>";
        let cleaned = strip_html_and_clean(raw);
        assert_eq!(cleaned, "OpenRouter pledges $150,000 in tokens & patrons join!");
    }

    #[test]
    fn test_html_sanitization_scripts_styles_comments_entities() {
        let raw = "&lt;script&gt;alert('xss')&lt;/script&gt;<style>body{color:red}</style><!-- secret --><p>Hello</p><p data-x=\"a > b\">World&#33; &#x202e;evil\u{0007}</p>";
        let cleaned = strip_html_and_clean(raw);
        assert!(!cleaned.contains("alert"));
        assert!(!cleaned.contains("color:red"));
        assert!(!cleaned.contains("secret"));
        assert!(!cleaned.contains('\u{202e}'));
        assert!(!cleaned.contains('\u{0007}'));
        assert_eq!(cleaned, "Hello World! evil");

        // Unclosed script tag drops remainder safely
        assert_eq!(strip_html_and_clean("Safe <SCRIPT>steal()"), "Safe");

        // Multi-byte UTF-8 truncation must never panic
        let utf8_long = "ğüşiöçİĞÜŞÖÇ ".repeat(30);
        let truncated = strip_html_and_clean(&utf8_long);
        assert!(truncated.ends_with("..."));
        assert!(truncated.chars().count() <= 220);

        // Numeric control char entity must be stripped
        assert_eq!(strip_html_and_clean("ok&#0;&#x1b;done"), "okdone");
    }

    #[test]
    fn test_safe_https_url_validation() {
        assert!(is_safe_https_url("https://omarchy.org/news/2026/09/post"));
        assert!(is_safe_https_url("https://github.com/omacom/omarchy/releases/tag/v4.0.3"));
        assert!(is_safe_https_url("https://example.com:8443/path?a=1#frag"));

        assert!(!is_safe_https_url(""));
        assert!(!is_safe_https_url("http://omarchy.org/news"));
        assert!(!is_safe_https_url("javascript:alert(1)"));
        assert!(!is_safe_https_url("file:///etc/passwd"));
        assert!(!is_safe_https_url("data:text/html,<script>alert(1)</script>"));
        assert!(!is_safe_https_url("https://user:pass@omarchy.org/"));
        assert!(!is_safe_https_url("https://omarchy.org/a b"));
        assert!(!is_safe_https_url("https://omarchy.org/\nHeader"));
        assert!(!is_safe_https_url("https://omarchy.org/\\evil"));
        assert!(!is_safe_https_url("https://omarchy.org/\u{202e}test"));
        assert!(!is_safe_https_url("https://..evil.com/"));
        assert!(!is_safe_https_url("https://example.com:0/"));
        assert!(!is_safe_https_url("https://example.com:99999/"));
        assert!(!is_safe_https_url("https://-bad.example.com/"));
    }

    #[test]
    fn test_version_tag_and_category() {
        assert!(is_version_tag("v4.0.3: fix"));
        assert!(is_version_tag("V5.0.0"));
        assert!(!is_version_tag("very important update"));
        assert_eq!(detect_category("very important update", false), "News");
        assert_eq!(detect_category("v4.0.3: security fix", false), "Release");
    }

    #[test]
    fn test_parse_rss_item() {
        let sample = r#"
<rss version="2.0" xmlns:dc="http://purl.org/dc/elements/1.1/">
  <channel>
    <item>
      <title>Omarchy.org redesign launches with 29 languages</title>
      <link>https://omarchy.org/news/2026/09/omarchy-org-redesign-launches-with-29-languages</link>
      <pubDate>Mon, 07 Sep 2026 18:15:00 GMT</pubDate>
      <dc:creator>DHH</dc:creator>
      <description><![CDATA[A fun, retro, beautiful new home for Omarchy.]]></description>
    </item>
    <item rdf:about="x">
      <title><![CDATA[Unsafe <script>x()</script>link item]]></title>
      <link>javascript:alert(1)</link>
      <pubDate>Mon, 07 Sep 2026 18:15:00 GMT</pubDate>
      <description><![CDATA[<p>Body</p><![CDATA[]]>]]></description>
    </item>
  </channel>
</rss>"#;
        let articles = parse_rss(sample);
        assert_eq!(articles.len(), 2);
        assert_eq!(articles[0].title, "Omarchy.org redesign launches with 29 languages");
        assert_eq!(articles[0].date, "2026-09-07");
        assert_eq!(articles[0].author, "DHH");
        assert_eq!(articles[0].category, "Distro");
        assert_eq!(articles[0].excerpt, "A fun, retro, beautiful new home for Omarchy.");
        assert_eq!(
            articles[0].url,
            "https://omarchy.org/news/2026/09/omarchy-org-redesign-launches-with-29-languages"
        );
        assert_eq!(articles[1].title, "Unsafe link item");
        assert_eq!(articles[1].url, "");
    }

    #[test]
    fn test_parse_atom_releases() {
        let sample = r#"
<feed xmlns="http://www.w3.org/2005/Atom">
  <entry>
    <id>tag:github.com,2008:Repository/994093166/v4.0.3</id>
    <updated>2026-09-08T16:49:55Z</updated>
    <link rel="self" href="https://github.com/omacom/omarchy/releases.atom"/>
    <link rel="alternate" type="text/html" href='https://github.com/omacom/omarchy/releases/tag/v4.0.3?a=1&amp;b=2'/>
    <title>v4.0.3: Credit @Chainfire for the asdcontrol security report</title>
    <content type="html">&lt;p&gt;Chainfire reported security fix.&lt;/p&gt;</content>
    <author><name>ryanrhughes</name></author>
  </entry>
  <entry>
    <title>v4.0.4: Bad link</title>
    <updated>2026-09-09T00:00:00Z</updated>
    <link rel="alternate" href="http://insecure.example.com/v4.0.4"/>
    <content/>
  </entry>
</feed>"#;
        let articles = parse_atom_releases(sample);
        assert_eq!(articles.len(), 2);
        assert_eq!(articles[0].title, "v4.0.3: Credit @Chainfire for the asdcontrol security report");
        assert_eq!(articles[0].date, "2026-09-08");
        assert_eq!(articles[0].author, "ryanrhughes");
        assert_eq!(articles[0].category, "Release");
        assert_eq!(articles[0].excerpt, "Chainfire reported security fix.");
        assert_eq!(
            articles[0].url,
            "https://github.com/omacom/omarchy/releases/tag/v4.0.3?a=1&b=2"
        );
        assert_eq!(articles[1].url, "");
        assert_eq!(articles[1].excerpt, "");
        assert_eq!(extract_xml_tag("<titlebar>wrong</titlebar><title>ok</title>", "title"), "ok");
        assert_eq!(extract_xml_tag("<content><![CDATA[]]></content>", "content"), "");
    }
}
