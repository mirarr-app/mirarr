import 'package:Mirarr/functions/tmdb_account_actions.dart';
import 'package:flutter/material.dart';

Future<void> addRating(String sessionId, int serieId, double userScore,
        BuildContext context) =>
    submitTmdbRating(
      mediaType: 'tv',
      mediaId: serieId,
      value: userScore,
      sessionId: sessionId,
      context: context,
    );

Future<void> removeRating(
        String sessionId, int serieId, BuildContext context) =>
    deleteTmdbRating(
      mediaType: 'tv',
      mediaId: serieId,
      sessionId: sessionId,
      context: context,
    );

Future<void> addWatchList(String accountId, String sessionId, int serieId,
        BuildContext context) =>
    updateTmdbAccountList(
      mediaType: 'tv',
      mediaId: serieId,
      listType: 'watchlist',
      add: true,
      accountId: accountId,
      sessionId: sessionId,
      context: context,
    );

Future<void> addFavorite(String accountId, String sessionId, int serieId,
        BuildContext context) =>
    updateTmdbAccountList(
      mediaType: 'tv',
      mediaId: serieId,
      listType: 'favorite',
      add: true,
      accountId: accountId,
      sessionId: sessionId,
      context: context,
    );

Future<void> removeFromWatchList(String accountId, String sessionId,
        int serieId, BuildContext context) =>
    updateTmdbAccountList(
      mediaType: 'tv',
      mediaId: serieId,
      listType: 'watchlist',
      add: false,
      accountId: accountId,
      sessionId: sessionId,
      context: context,
    );

Future<void> removeFromFavorite(String accountId, String sessionId, int serieId,
        BuildContext context) =>
    updateTmdbAccountList(
      mediaType: 'tv',
      mediaId: serieId,
      listType: 'favorite',
      add: false,
      accountId: accountId,
      sessionId: sessionId,
      context: context,
    );
