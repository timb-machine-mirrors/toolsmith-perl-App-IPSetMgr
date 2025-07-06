#!/usr/bin/perl
#################################################################
#################################################################

use strict;

#################################################################
#################################################################
##
## This is a base class for any modules used as
##
##  * Supplier
##  * Command
##  * Consumer
##
## modules.
##
#################################################################
#################################################################

package App::IPSetMgr::base;

$App::IPSetMgr::base::VERSION = '1.0';

use App::IPSetMgr::core;
use base qw(App::IPSetMgr::core);

use Data::Dumper;
$Data::Dumper::Indent = 1;
$Data::Dumper::Sortkeys = 1;

#################################################################
#################################################################

#################################################################
#################################################################
##
## Properties from main, as required by Commands
## Basic properties are read only.
## Overidding should be done with care.


sub interactive { my $self = shift; return $self->main->interactive; }
sub dbh         { my $self = shift; return $self->main->dbh; }
sub filename    { my $self = shift; return $self->main->filename; }
sub apply       { my $self = shift; return $self->main->apply; }
sub remove      { my $self = shift; return $self->main->remove; }
sub source      { my $self = shift; return $self->main->source; }
sub format      { my $self = shift; return $self->main->format; }


#################################################################
#################################################################

1;

#################################################################
#################################################################

__END__

=head1 NAME

B<App::IPSetMgr::base> - base class for all commands

=head1 VERSION

version 1.0

=cut

#################################################################
## vi: sw=4 et
#################################################################
