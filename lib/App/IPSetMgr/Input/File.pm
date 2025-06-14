#!/usr/bin/perl
#################################################################
#################################################################

use strict;

#################################################################
#################################################################
##
## File-type Input Handler
##
## This 
##
#################################################################
#################################################################

package App::IPSetMgr::Input::File;

$App::IPSetMgr::Input::File::VERSION = '1.0';

use App::IPSetMgr::Input::base;
use base qw(App::IPSetMgr::Input::base);

use File::Watch;

use Data::Dumper;
$Data::Dumper::Indent = 1;
$Data::Dumper::Sortkeys = 1;

#################################################################
#################################################################

sub
new
{
    my $protoverse = shift;
    my $class      = ref($protoverse) || $protoverse;

    my $self = $class->SUPER::new( shift || {}, @_,
        {
            # For commands that could support a file
            'filename'          => undef,
            'filter'            => undef,
        } );

    return undef
        if ! $self->main;

    #print Dumper($self);

    return $self;
}

sub
preflight_check
{
    my $self = shift;

    # check we have minimum number of parameters for this
    $self->fail( 1, "Input file not defined" )
        if ! $self->filename;
    $self->fail( 1, "Output queue not defined" )
        if ! $self->queue;

    # Open files and prepare for action
    $self->_fh( File::Watch->new( 'filename' => $self->filename, 'filter' => $self->filter ) );

    print STDERR $self->Dump;

    return 1;
}
 
#################################################################
#################################################################

sub die { my $self = shift; return $self->main->die(@_); }

#################################################################
#################################################################

1;

#################################################################
#################################################################

__END__

=head1 NAME

B<App::IPSetMgr::Input::File> - tail of file

=head1 SYNOPSIS

...

=head1 OPTIONS

=head1 VERSION

version 1.0


=cut

#################################################################
#################################################################


#################################################################
## vi: sw=4 et
#################################################################
