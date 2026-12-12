///|
let version : String = "0.1.0"

///|
fn diff_options(formats : String) -> ArrayView[@argparse.OptionArg] {
  [
    @argparse.OptionArg(
      "base",
      long="base",
      about="Base ref or commit (required)",
      required=true,
    ),
    @argparse.OptionArg(
      "head",
      long="head",
      about="Head ref or commit (default HEAD)",
    ),
    @argparse.OptionArg(
      "config",
      long="config",
      about="Configuration path (default .moongate.json)",
    ),
    @argparse.OptionArg(
      "config-ref",
      long="config-ref",
      about="Read the configuration from this commit instead of the working tree",
    ),
    @argparse.OptionArg("format", long="format", about=formats),
  ]
}

///|
fn build_command() -> @argparse.Command {
  let validate = @argparse.Command(
    "validate",
    about="Validate a Moongate configuration file",
    options=[
      @argparse.OptionArg(
        "config",
        long="config",
        about="Configuration path (default .moongate.json)",
      ),
      @argparse.OptionArg(
        "format",
        long="format",
        about="Output format: text, json or github",
      ),
    ],
  )
  let check = @argparse.Command(
    "check",
    about="Evaluate committed changes against the configured rules",
    flags=[
      @argparse.FlagArg(
        "report-json",
        long="report-json",
        about="Also write the JSON report to stderr, framed by \"--- moongate report begin ---\" and \"--- moongate report end ---\" lines because that stream also carries diagnostics",
      ),
    ],
    options=diff_options("Output format: text, json or github"),
  )
  let plan = @argparse.Command(
    "plan",
    about="Inspect selected paths and request sizes offline",
    flags=[
      @argparse.FlagArg(
        "include-requests",
        long="include-requests",
        about="Include complete request bodies with source code (requires --format json)",
      ),
    ],
    options=diff_options("Output format: text or json"),
  )
  let replay = @argparse.Command(
    "replay",
    about="Test policy scope on saved changes offline",
    options=[
      @argparse.OptionArg(
        "cases",
        long="cases",
        about="Case file (default .moongate.cases.json)",
      ),
      @argparse.OptionArg(
        "config",
        long="config",
        about="Policy path (default .moongate.json)",
      ),
      @argparse.OptionArg(
        "config-ref",
        long="config-ref",
        about="Read the candidate policy from this commit",
      ),
      @argparse.OptionArg(
        "against",
        long="against",
        about="Compare with the policy at this commit",
      ),
      @argparse.OptionArg(
        "format",
        long="format",
        about="Output format: text or json",
      ),
    ],
  )
  @argparse.Command("moongate", about="Semantic CI gatekeeper", version~, subcommands=[
    validate, plan, replay, check,
  ])
}

///|
fn single(
  matches : @argparse.Matches,
  name : String,
  fallback : String,
) -> String {
  match matches.values.get(name) {
    Some(values) =>
      if values.is_empty() {
        fallback
      } else {
        values[values.length() - 1]
      }
    None => fallback
  }
}

///|
fn optional(matches : @argparse.Matches, name : String) -> String? {
  match matches.values.get(name) {
    Some(values) =>
      if values.is_empty() {
        None
      } else {
        Some(values[values.length() - 1])
      }
    None => None
  }
}

///|
async fn emit_out(text : String) -> Unit {
  if !text.is_empty() {
    (@host.current().write_stdout)(text) catch {
      _ => ()
    }
  }
}

///|
async fn emit_err(text : String) -> Unit {
  if !text.is_empty() {
    (@host.current().write_stderr)(text) catch {
      _ => ()
    }
  }
}

///|
/// Parses arguments and runs the requested command, returning the exit code.
/// The executable's entry point installs a host backend and exits with it.
pub async fn run() -> Int {
  let argv = (@host.current().args)() catch { _ => [] }
  let args = if argv.length() > 1 { argv[1:].to_owned() } else { [] }
  let command = build_command()
  let matches = command.parse(argv=args[:]) catch {
    err => {
      emit_err(@core.sanitize_block(err.to_string()) + "\n")
      return 2
    }
  }
  match matches.subcommand {
    None => {
      emit_out(@core.sanitize_block(command.render_help()) + "\n")
      2
    }
    Some(("validate", sub)) => run_validate(sub)
    Some(("check", sub)) => run_diff(sub, offline=false)
    Some(("plan", sub)) => run_diff(sub, offline=true)
    Some(("replay", sub)) => run_replay(sub)
    Some((name, _)) => {
      emit_err("Unknown subcommand '\{@core.sanitize_line(name)}'.\n")
      2
    }
  }
}

///|
async fn run_validate(matches : @argparse.Matches) -> Int {
  let format = @core.parse_format(single(matches, "format", "text")) catch {
    err => {
      emit_err(@core.safe_message(err) + "\n")
      return 2
    }
  }
  let path = single(matches, "config", ".moongate.json")
  match
    (try @runner.validate_config(path) catch {
      err => Err(@core.safe_message(err))
    } noraise {
      config => Ok(config)
    }) {
    Ok(config) => {
      emit_out(@core.render_validation(Some(config.rules.length()), [], format))
      0
    }
    Err(message) => {
      let text = @core.render_validation(None, [message], format)
      match format {
        @core.FormatText => emit_err(text)
        _ => emit_out(text)
      }
      2
    }
  }
}

///|
/// The JSON report shares stderr with diagnostics and with anything the host
/// runtime prints there, so it is framed by lines no report can contain.
let report_begin : String = "--- moongate report begin ---"

///|
let report_end : String = "--- moongate report end ---"

///|
async fn run_diff(matches : @argparse.Matches, offline~ : Bool) -> Int {
  let format = @core.parse_format(single(matches, "format", "text")) catch {
    err => {
      emit_err(@core.safe_message(err) + "\n")
      return 2
    }
  }
  let options : @runner.CheckOptions = {
    base: single(matches, "base", ""),
    head: single(matches, "head", "HEAD"),
    config_path: single(matches, "config", ".moongate.json"),
    config_ref: optional(matches, "config-ref"),
  }
  if options.base.is_empty() {
    emit_err("--base is required.\n")
    return 2
  }
  if offline {
    let include_requests = matches.flags.get("include-requests") is Some(true)
    if format == @core.FormatGithub {
      emit_err("plan supports only text and json output.\n")
      return 2
    }
    if include_requests && format != @core.FormatJson {
      emit_err("--include-requests requires --format json.\n")
      return 2
    }
    let prepared = @runner.plan(options)
    if format == @core.FormatJson {
      emit_out(prepared.render_json(include_requests~))
    } else {
      emit_out(prepared.render_text())
    }
    return prepared.exit_code()
  }
  let report = @runner.check(options)
  emit_out(@core.render_report(report, format))
  // A caller that consumes annotations on stdout still needs the structured
  // result; re-running `check` to get it would mean a second paid evaluation.
  // stderr also carries diagnostics and whatever the host runtime decides to
  // print there, so the document is framed rather than left to be found.
  if matches.flags.get("report-json") is Some(true) {
    emit_err(
      report_begin +
      "\n" +
      @core.render_report(report, @core.FormatJson) +
      report_end +
      "\n",
    )
  }
  report.exit_code()
}

///|
async fn run_replay(matches : @argparse.Matches) -> Int {
  let format = single(matches, "format", "text")
  if format != "text" && format != "json" {
    emit_err("replay supports only text and json output.\n")
    return 2
  }
  let report = @runner.replay({
    cases_path: single(matches, "cases", ".moongate.cases.json"),
    config_path: single(matches, "config", ".moongate.json"),
    config_ref: optional(matches, "config-ref"),
    against: optional(matches, "against"),
  })
  if format == "json" {
    emit_out(report.json.stringify() + "\n")
  } else {
    emit_out(report.text)
  }
  report.exit_code
}
