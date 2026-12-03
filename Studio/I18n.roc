I18n := [].{
    strings = |table,language| {
        rows = table.split_on("\n")
        index = (rows.first() ?? "").split_on("\t").find_first_index(|code| code == language) ?? 1
        var $result = Dict.empty()
        for row in rows.drop_first(1) {
            cells = row.split_on("\t")
            if cells.len() == 8 { $result = $result.insert(cells.get(0) ?? "",cells.get(index) ?? "") }
        }
        $result
    }
}
