///|
/// A plan contains only local Git and policy data. No credentials are needed
/// to prepare it. Serialized bodies stay private unless explicitly requested.
pub struct Plan {
  priv mut base : String?
  priv mut head : String?
  priv mut merge_base : String?
  priv mut config_ref : String?
  priv mut model : String
  priv items : Array[PlannedRule]
  priv batches : Array[Batch]
  priv unmatched : Array[String]
  priv errors : Array[String]
}

///|
priv enum Route {
  Skip
  Unavailable(String)
  Ready(Int)
}

///|
priv struct PlannedRule {
  rule : @core.Rule
  paths : Array[String]
  mut route : Route
}

///|
priv struct Group {
  changes : Array[ChangeRecord]
  context : Array[String]
  items : Array[PlannedRule]
}

///|
priv struct Batch {
  ids : Array[String]
  bytes : Int
  body : String
}

///|
pub async fn plan(options : CheckOptions) -> Plan {
  let prepared = Plan::new()
  prepared.collect(options) catch {
    err => prepared.errors.push(@core.safe_message(err))
  }
  prepared
}

///|
fn Plan::new() -> Plan {
  {
    base: None,
    head: None,
    merge_base: None,
    config_ref: None,
    model: @core.default_model,
    items: [],
    batches: [],
    unmatched: [],
    errors: [],
  }
}

///|
async fn Plan::collect(self : Plan, options : CheckOptions) -> Unit {
  assert_repo_root()
  let base = resolve_commit(options.base, "base")
  let head = resolve_commit(options.head, "head")
  self.base = Some(base)
  self.head = Some(head)
  let config_text = match options.config_ref {
    Some(ref_name) => {
      let oid = resolve_commit(ref_name, "config ref")
      self.config_ref = Some(oid)
      config_from_commit(oid, options.config_path)
    }
    None => read_local_config(options.config_path)
  }
  let config = @core.parse_config(config_text)
  self.model = config.model
  let mb = merge_base(base, head)
  self.merge_base = Some(mb)
  let changes = raw_changes(mb, head)
  self.select(config, base, head, mb, changes)
}

///|
/// Both sides of a policy comparison see the very same immutable changes.
async fn Plan::select(
  self : Plan,
  config : @core.Config,
  base : String,
  head : String,
  mb : String,
  changes : Array[ChangeRecord],
) -> Unit {
  // Replay prepares both sides directly from one resolved diff. Each must
  // pack its own model, including when the names have equal byte lengths.
  self.model = config.model
  let covered : Map[String, Unit] = Map([])
  let groups : Map[String, Group] = Map([])
  for rule in config.rules {
    let selected = select_records(rule, changes)
    let paths = change_paths(selected)
    let item : PlannedRule = { rule, paths, route: Skip, }
    self.items.push(item)
    if selected.is_empty() {
      continue
    }
    for path in paths {
      covered[path] = ()
    }
    let context = rule.context.copy()
    context.sort()
    for path in context {
      covered[path] = ()
    }
    // Within a single immutable diff, the status and both projected paths
    // identify the blobs. Group before reading them, including both sides of
    // renames, so a narrower rule never inherits a wider rule's evidence.
    let key = selection_key(selected, context)
    match groups.get(key) {
      None => groups[key] = { changes: selected, context, items: [item], }
      Some(group) => group.items.push(item)
    }
  }
  for path in change_paths(changes) {
    if !covered.contains(path) {
      self.unmatched.push(path)
    }
  }
  for _, group in groups {
    try build_state(base, head, mb, group.changes, group.context) catch {
      err =>
        for item in group.items {
          item.route = Unavailable(@core.safe_message(err))
        }
    } noraise {
      state => self.pack(state, group.items)
    }
  }
}

///|
fn change_paths(changes : Array[ChangeRecord]) -> Array[String] {
  let paths = []
  for change in changes {
    if change.old_path is Some(path) && change.new_path != change.old_path {
      paths.push(path)
    }
    if change.new_path is Some(path) {
      paths.push(path)
    }
  }
  paths
}

///|
fn selection_key(
  changes : Array[ChangeRecord],
  context : Array[String],
) -> String {
  // Neither a Git path nor a validated context path can contain NUL. An
  // empty status separates the fixed triples from the list of context paths.
  let fields : Array[String] = []
  for change in changes {
    fields.push(change.status)
    fields.push(change.old_path.unwrap_or(""))
    fields.push(change.new_path.unwrap_or(""))
  }
  fields.push("")
  for path in context {
    fields.push(path)
  }
  fields.join("\u{0}")
}

///|
/// The state is indivisible. Adding a question to an object adds its encoded
/// key and value, a colon, and (except for the first one) a comma.
fn Plan::pack(self : Plan, state : Json, items : Array[PlannedRule]) -> Unit {
  let overhead = json_bytes(build_request(self.model, state, []))
  let current : Array[@core.Rule] = []
  let mut bytes = overhead
  for item in items {
    let rule = item.rule
    let size = json_bytes(Json::string(rule.id)) +
      1 +
      json_bytes(question(rule))
    if overhead + size > max_request_bytes {
      item.route = Unavailable(budget_message)
      continue
    }
    if !current.is_empty() && bytes + 1 + size > max_request_bytes {
      self.add_batch(state, current)
      current.clear()
      bytes = overhead
    }
    item.route = Ready(self.batches.length())
    if !current.is_empty() {
      bytes += 1
    }
    bytes += size
    current.push(rule)
  }
  if !current.is_empty() {
    self.add_batch(state, current)
  }
}

///|
fn Plan::add_batch(
  self : Plan,
  state : Json,
  rules : Array[@core.Rule],
) -> Unit {
  self.batches.push(Batch::make(self.model, state, rules[:]))
}

///|
let budget_message : String = "Evidence is larger than the \{max_request_bytes} byte request budget. Narrow the rule's globs or split the change."

///|
fn select_records(
  rule : @core.Rule,
  records : Array[ChangeRecord],
) -> Array[ChangeRecord] {
  let out : Array[ChangeRecord] = []
  for record in records {
    let before = match record.old_path {
      Some(path) => @core.selected(rule.globs, rule.exclude, path)
      None => false
    }
    let after = match record.new_path {
      Some(path) => @core.selected(rule.globs, rule.exclude, path)
      None => false
    }
    // Git pairs a move before the rule sees the paths. A move across a
    // selection boundary is a deletion or addition from this rule's point of
    // view. Neither the path nor a patch from the other side may be sent.
    if (record.status == "R" || record.status == "C") && before != after {
      if after {
        out.push({
          ..record,
          status: "A",
          old_oid: null_oid,
          old_mode: "000000",
          old_path: None,
        })
      } else if record.status == "R" {
        out.push({
          ..record,
          status: "D",
          new_oid: null_oid,
          new_mode: "000000",
          new_path: None,
        })
      }
    } else if before || after {
      out.push(record)
    }
  }
  out
}

///|
/// Assembles the complete evidence unit for one rule. A cross-file rule is
/// never split, so it can never pass on a fragment of its evidence.
async fn build_state(
  base : String,
  head : String,
  mb : String,
  records : Array[ChangeRecord],
  context_paths : Array[String],
) -> Json {
  // Raw strings are a lower bound on the serialized request. Stop before
  // accumulating the rest of an already impossible change.
  let mut remaining = max_request_bytes
  let changes : Array[Json] = []
  for record in records {
    let patch = record_patch(record)
    remaining -= @utf8.encode(patch).length()
    if remaining < 0 {
      raise @core.GateError(budget_message)
    }
    changes.push(
      Json::object({
        "status": Json::string(record.status),
        "old_path": match record.old_path {
          Some(path) => Json::string(path)
          None => Json::null()
        },
        "new_path": match record.new_path {
          Some(path) => Json::string(path)
          None => Json::null()
        },
        "old_mode": Json::string(record.old_mode),
        "new_mode": Json::string(record.new_mode),
        "patch": Json::string(patch),
      }),
    )
  }
  let context : Array[Json] = []
  for path in context_paths {
    let before = context_text(mb, path)
    let after = context_text(head, path)
    if before is None && after is None {
      raise @core.GateError(
        "Context path '\{@core.sanitize_line(path)}' does not exist at either revision.",
      )
    }
    for value in [before, after] {
      if value is Some(content) {
        remaining -= @utf8.encode(content).length()
        if remaining < 0 {
          raise @core.GateError(budget_message)
        }
      }
    }
    context.push(
      Json::object({
        "path": Json::string(path),
        "before": match before {
          Some(text) => Json::string(text)
          None => Json::null()
        },
        "after": match after {
          Some(text) => Json::string(text)
          None => Json::null()
        },
      }),
    )
  }
  Json::object({
    "base": Json::string(base),
    "head": Json::string(head),
    "merge_base": Json::string(mb),
    "changes": Json::array(changes),
    "context": Json::array(context),
  })
}
