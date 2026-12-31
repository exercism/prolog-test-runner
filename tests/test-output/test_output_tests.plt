:- begin_tests(output_cases).

    test(first_output) :-
        write(first_output).

    test(second_output) :-
        write(second_output).

    test(long_output) :-
        format('~501s', [x]).

:- end_tests(output_cases).
