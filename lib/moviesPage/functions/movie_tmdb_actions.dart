import 'package:Mirarr/functions/tmdb_account_actions.dart';
import 'package:flutter/material.dart';

Future<void> addWatchList(String accountId, String sessionId, int movieId,
        BuildContext context) =>
    updateTmdbAccountList(
      mediaType: 'movie',
      mediaId: movieId,
      listType: 'watchlist',
      add: true,
      accountId: accountId,
      sessionId: sessionId,
      context: context,
    );

Future<void> addRating(String sessionId, int movieId, double userScore,
        BuildContext context) =>
    submitTmdbRating(
      mediaType: 'movie',
      mediaId: movieId,
      value: userScore,
      sessionId: sessionId,
      context: context,
    );

Future<void> removeRating(
        String sessionId, int movieId, BuildContext context) =>
    deleteTmdbRating(
      mediaType: 'movie',
      mediaId: movieId,
      sessionId: sessionId,
      context: context,
    );

Future<void> addFavorite(String accountId, String sessionId, int movieId,
        BuildContext context) =>
    updateTmdbAccountList(
      mediaType: 'movie',
      mediaId: movieId,
      listType: 'favorite',
      add: true,
      accountId: accountId,
      sessionId: sessionId,
      context: context,
    );

Future<void> removeFromWatchList(String accountId, String sessionId,
        int movieId, BuildContext context) =>
    updateTmdbAccountList(
      mediaType: 'movie',
      mediaId: movieId,
      listType: 'watchlist',
      add: false,
      accountId: accountId,
      sessionId: sessionId,
      context: context,
    );

Future<void> removeFromFavorite(String accountId, String sessionId, int movieId,
        BuildContext context) =>
    updateTmdbAccountList(
      mediaType: 'movie',
      mediaId: movieId,
      listType: 'favorite',
      add: false,
      accountId: accountId,
      sessionId: sessionId,
      context: context,
    );
