% Build the Exercism v2 results object for the server-side Prolog runner.
% The previous shell runner inferred one suite-level status from SWI-Prolog's
% exit code and returned its formatted transcript as one message; it could
% not report individual test results, test code, or test-scoped user output.
%
% Flow:
% 1. main/0 loads the solution and PLUnit file and discovers tests in source order.
% 2. PLUnit message hooks record outcomes keyed by unit/test name and capture
%    stdout/stderr during each test.
% 3. test_result/2 combines each outcome with its test clause and captured output;
%    aggregate_status/3 maps the results to the v2 top-level status.
% 4. write_results/2 serializes the complete result object to results.json.
%
% bin/run.sh remains the process launcher and passes the input/output paths;
% this file owns structured test collection and v2 result serialization.
:- use_module(library(http/json)).
:- use_module(library(memfile)).
:- use_module(library(apply), [include/3, maplist/3]).
:- use_module(library(plunit)).

:- dynamic active_capture/7.
:- dynamic captured_output/3.
:- dynamic test_event/4.
:- multifile user:message_hook/3.
:- dynamic user:message_hook/3.

user:message_hook(plunit(begin(Unit:Name, _, _)), _, _) :-
    !,
    begin_capture(Unit, Name).
user:message_hook(plunit(end(Unit:Name, _, _)), _, _) :-
    !,
    end_capture(Unit, Name).
user:message_hook(plunit(failed(Unit:Name, _, _, How, _, _)), _, _) :-
    !,
    outcome_for_failure(How, Status, Message),
    record_test_event(Unit, Name, Status, Message).
user:message_hook(plunit(timeout(Unit:Name, _, _, Limit, _)), _, _) :-
    !,
    format(string(Message), 'Test exceeded its time limit (~w seconds).',
           [Limit]),
    record_test_event(Unit, Name, error, Message).
user:message_hook(plunit(progress(Unit:Name, Status, _, _)), _, _) :-
    passing_progress(Status),
    !,
    record_test_event(Unit, Name, pass, null).
user:message_hook(plunit(nondet(_, Unit:Name, _)), _, _) :-
    !,
    record_test_event(Unit, Name, pass, null).
user:message_hook(plunit(_), _, _) :-
    !.

begin_capture(Unit, Name) :-
    new_memory_file(Memory),
    open_memory_file(Memory, write, Stream),
    current_input(Input),
    current_output(Output),
    current_stream(_, _, Error),
    stream_property(Error, alias(user_error)),
    assertz(active_capture(Unit, Name, Memory, Stream, Input, Output, Error)),
    set_prolog_IO(Input, Stream, Stream).

end_capture(Unit, Name) :-
    retract(active_capture(Unit, Name, Memory, Stream, Input, Output, Error)),
    set_prolog_IO(Input, Output, Error),
    close(Stream),
    memory_file_to_string(Memory, Text),
    free_memory_file(Memory),
    (   captured_output(Unit, Name, Previous)
    ->  string_concat(Previous, Text, Combined),
        retractall(captured_output(Unit, Name, _)),
        assertz(captured_output(Unit, Name, Combined))
    ;   assertz(captured_output(Unit, Name, Text))
    ).

main :-
    getenv('RUN_IMPLEMENTATION_FILE', Implementation),
    getenv('RUN_TESTS_FILE', TestFile),
    getenv('RUN_RESULTS_FILE', ResultsFile),
    catch((run_suite(Implementation, TestFile, Results)
          -> true
          ;  error_result('The Prolog source files could not be loaded.',
                          [], Results)),
          Error, runner_error(Error, Results)),
    write_results(ResultsFile, Results).

run_suite(Implementation, TestFile, Results) :-
    exists_file(Implementation),
    exists_file(TestFile),
    ignore(load_files(Implementation, [silent(false)])),
    ignore(load_files(TestFile, [silent(false)])),
    ordered_tests(Tests),
    (   Tests == []
    ->  error_result('No tests were discovered.', [], Results)
    ;   set_test_options([jobs(1), output(always), format(log)]),
        run_tests(all, [summary(_)]),
        include(runnable_test, Tests, RunnableTests),
        maplist(test_result, RunnableTests, TestResults),
        aggregate_status(TestResults, Status, Message),
        Results = _{version:2, status:Status, message:Message,
                    tests:TestResults}
    ).

runner_error(Error, Results) :-
    error_text(Error, Message),
    string_concat('Could not run the Prolog tests: ', Message, FullMessage),
    error_result(FullMessage, [], Results).

error_result(Message, Tests, _{version:2, status:error, message:Message,
                                tests:Tests}).

ordered_tests(Tests) :-
    findall(test(Unit, Name, Line, Body),
            current_test(Unit, Name, Line, Body, _),
            Unsorted),
    index_tests(Unsorted, 1, Indexed),
    keysort(Indexed, Ordered),
    pairs_values(Ordered, Tests).

index_tests([], _, []).
index_tests([test(Unit, Name, Line, Body)|Rest], Index,
           [Line-Index-test(Unit, Name, Line, Body)|Indexed]) :-
    Next is Index + 1,
    index_tests(Rest, Next, Indexed).

pairs_values([], []).
pairs_values([_-Value|Rest], [Value|Values]) :-
    pairs_values(Rest, Values).

runnable_test(test(Unit, Name, _Line, _Body)) :-
    test_event(Unit, Name, _, _).

test_result(test(Unit, Name, _Line, Body), Result) :-
    readable_test_code(Body, Code),
    readable_name(Name, DisplayName),
    test_event(Unit, Name, Status, Message),
    test_output(Unit, Name, Output),
    Result = _{name:DisplayName, status:Status, message:Message,
               test_code:Code, output:Output}.

readable_test_code(TestBody, Code) :-
    (   clause(TestBody, BodyWithCut)
    ->  strip_test_cut(BodyWithCut, Body)
    ;   Body = TestBody
    ),
    term_string(Body, Code,
                [quoted(true), numbervars(true), spacing(next_argument)]).

strip_test_cut((!, Body), Body) :- !.
strip_test_cut(Body, Body).

readable_name(Name, DisplayName) :-
    atom_chars(Name, Characters),
    maplist(name_character, Characters, DisplayCharacters),
    atom_chars(DisplayAtom, DisplayCharacters),
    atom_string(DisplayAtom, DisplayName).

name_character('_', ' ') :- !.
name_character(Character, Character).

passing_progress(passed).
passing_progress(nondet).
passing_progress(fixme(passed)).

record_test_event(Unit, Name, Status, Message) :-
    (   test_event(Unit, Name, ExistingStatus, _),
        ExistingStatus \== pass,
        Status == pass
    ->  true
    ;   retractall(test_event(Unit, Name, _, _)),
        assertz(test_event(Unit, Name, Status, Message))
    ).

outcome_for_failure(How, error, Message) :-
    exception_result(How, Exception),
    !,
    error_text(Exception, Message).
outcome_for_failure(How, fail, Message) :-
    failure_text(How, Message).

exception_result(throw(Exception), Exception).
exception_result(setup_failed(throw(Exception)), Exception).
exception_result(cleanup_failed(throw(Exception)), Exception).

failure_text(failed, 'The test goal failed.').
failure_text(succeeded, 'The test goal succeeded when failure was expected.').
failure_text(How, Message) :-
    term_string(How, Detail, [quoted(true), numbervars(true)]),
    string_concat('The test failed: ', Detail, Message).

error_text(Error, Message) :-
    (   Error = error(_, _)
    ;   Error = error(_)
    ),
    !,
    (   catch(message_to_string(Error, Text), _, fail),
        Text \== ''
    ->  Message = Text
    ;   term_string(Error, Message, [quoted(true), numbervars(true)])
    ).
error_text(Error, Message) :-
    term_string(Error, Message, [quoted(true), numbervars(true)]).

test_output(Unit, Name, Output) :-
    (   captured_output(Unit, Name, Captured)
    ->  truncate_output(Captured, Output)
    ;   Output = ""
    ).

truncate_output(Text, Output) :-
    string_length(Text, Length),
    (   Length > 500
    ->  sub_string(Text, 0, 500, _, Output)
    ;   Output = Text
    ).

aggregate_status(Tests, Status, Message) :-
    include_status(Tests, pass, Passes),
    include_status(Tests, fail, Failures),
    include_status(Tests, error, Errors),
    (   Tests == []
    ->  Status = error,
        Message = 'No tests were executed.'
    ;   Errors == Tests
    ->  Status = error,
        Message = 'All tests errored.'
    ;   Failures \== []
    ->  Status = fail,
        Message = null
    ;   Errors \== [], Passes \== []
    ->  Status = fail,
        Message = null
    ;   Errors \== []
    ->  Status = error,
        Message = 'All tests errored.'
    ;   Status = pass,
        Message = null
    ).

include_status([], _, []).
include_status([Test|Rest], Status, [Test|Matches]) :-
    get_dict(status, Test, Status),
    !,
    include_status(Rest, Status, Matches).
include_status([_|Rest], Status, Matches) :-
    include_status(Rest, Status, Matches).

write_results(Path, Results) :-
    setup_call_cleanup(
        open(Path, write, Stream, [encoding(utf8)]),
        json_write_dict(Stream, Results, [width(0)]),
        close(Stream)).
