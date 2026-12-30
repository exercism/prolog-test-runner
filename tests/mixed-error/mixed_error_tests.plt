:- begin_tests(mixed_cases).

    test(passing_case) :-
        true.

    test(errored_case) :-
        throw(mixed_error).

:- end_tests(mixed_cases).
