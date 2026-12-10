def pagination_context(page, data):
    current, last = page["page_number"], page["page_count"]
    numbers = sorted({1, last, *range(max(1, current - 2), min(last, current + 2) + 1)})
    return {"pagination": page, "page_numbers": numbers, "filters": data}
