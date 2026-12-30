:- begin_tests(error_cases).

    test(first_error) :-
        throw(first_error).

    test(second_error) :-
        throw(second_error).

:- end_tests(error_cases).
